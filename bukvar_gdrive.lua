--[[--
Google Drive para o plugin: o login por código (o "fluxo de TV" do OAuth, sem digitar senha no Kindle) e o
mesmo bukvar.json que o app usa (pasta "Bukvar", marcado com appProperties app=bukvar-app, escopo drive.file).

Sem rede e sem widgets: `http(req)` vem de fora ({method, url, headers, body} → status, corpo) e `state` é a
tabela que o plugin grava em disco (tokens, ids do arquivo e da pasta). Os testes passam um Google falso.

@module bukvar_gdrive
]]

local M = {}

M.SCOPE = "https://www.googleapis.com/auth/drive.file"
M.DEVICE_URL = "https://oauth2.googleapis.com/device/code"
M.TOKEN_URL = "https://oauth2.googleapis.com/token"
M.FILES = "https://www.googleapis.com/drive/v3/files"
M.UPLOAD = "https://www.googleapis.com/upload/drive/v3/files"
M.GRANT_DEVICE = "urn:ietf:params:oauth:grant-type:device_code"
-- os mesmos nomes do app (src/config.ts)
M.APP_TAG = "bukvar-app"
M.FOLDER = "Bukvar"
M.DATA_FILE = "bukvar.json"

--- Erro de login: o token não vale mais (é preciso entrar de novo com o código).
M.AUTH = "auth"

local function urlencode(s)
    return (tostring(s):gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end
M.urlencode = urlencode

local function form(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = urlencode(k) .. "=" .. urlencode(t[k]) end
    return table.concat(out, "&")
end
M.form = form

local Drive = {}
Drive.__index = Drive

--[[--
`opts`: http (função), decode/encode (JSON), clientId, clientSecret, state (tabela persistida), now (ms),
save(state) (chamada quando o state muda).
]]
function M.new(opts)
    local self = setmetatable({}, Drive)
    self.http = opts.http
    self.decode = opts.decode
    self.encode = opts.encode
    self.clientId = opts.clientId
    self.clientSecret = opts.clientSecret
    self.state = opts.state or {}
    self.now = opts.now or function() return os.time() * 1000 end
    self.saveState = opts.save or function() end
    return self
end

function Drive:json(body)
    if not body or body == "" then return {} end
    local ok, t = pcall(self.decode, body)
    if ok and type(t) == "table" then return t end
    return {}
end

function Drive:post(url, fields)
    return self.http{
        method = "POST",
        url = url,
        headers = { ["Content-Type"] = "application/x-www-form-urlencoded" },
        body = form(fields),
    }
end

function Drive:signedIn() return self.state.refresh_token ~= nil end

-- -------------------------------------------------------------------- login
--- Pede um código. Devolve {user_code, verification_url, device_code, interval, expires_in} ou nil e o erro.
function Drive:startLogin()
    local code, body = self:post(M.DEVICE_URL, { client_id = self.clientId, scope = M.SCOPE })
    local t = self:json(body)
    if code ~= 200 or not t.device_code then
        return nil, t.error_description or t.error or t.error_code or ("HTTP " .. tostring(code))
    end
    return {
        device_code = t.device_code,
        user_code = t.user_code,
        verification_url = t.verification_url or t.verification_uri or "https://www.google.com/device",
        interval = tonumber(t.interval) or 5,
        expires_in = tonumber(t.expires_in) or 1800,
    }
end

--[[--
Uma consulta da espera pelo login. Devolve "ok" (entrou; tokens no state), "wait" (ainda não), "slow" (espere
mais entre as consultas) ou nil e o erro ("denied" quando a pessoa recusou, "expired" quando o código venceu).
]]
function Drive:pollLogin(device_code)
    local code, body = self:post(M.TOKEN_URL, {
        client_id = self.clientId,
        client_secret = self.clientSecret,
        device_code = device_code,
        grant_type = M.GRANT_DEVICE,
    })
    local t = self:json(body)
    if code == 200 and t.access_token then
        self.state.refresh_token = t.refresh_token or self.state.refresh_token
        self.state.access_token = t.access_token
        self.state.expires_at = self.now() + (tonumber(t.expires_in) or 3600) * 1000
        self.saveState(self.state)
        return "ok"
    end
    local err = t.error
    if err == "authorization_pending" then return "wait" end
    if err == "slow_down" then return "slow" end
    if err == "access_denied" then return nil, "denied" end
    if err == "expired_token" or err == "invalid_grant" then return nil, "expired" end
    return nil, t.error_description or err or ("HTTP " .. tostring(code))
end

--- Sai da conta: esquece os tokens e os ids (os dados do Kindle ficam).
function Drive:signOut()
    for k in pairs(self.state) do self.state[k] = nil end
    self.saveState(self.state)
end

--- Um access token válido (renova pelo refresh token). nil e M.AUTH se o login não vale mais.
function Drive:token()
    local s = self.state
    if s.access_token and (s.expires_at or 0) > self.now() + 60000 then return s.access_token end
    if not s.refresh_token then return nil, M.AUTH end
    local code, body = self:post(M.TOKEN_URL, {
        client_id = self.clientId,
        client_secret = self.clientSecret,
        refresh_token = s.refresh_token,
        grant_type = "refresh_token",
    })
    local t = self:json(body)
    if code == 200 and t.access_token then
        s.access_token = t.access_token
        s.expires_at = self.now() + (tonumber(t.expires_in) or 3600) * 1000
        if t.refresh_token then s.refresh_token = t.refresh_token end
        self.saveState(s)
        return s.access_token
    end
    if t.error == "invalid_grant" or t.error == "unauthorized_client" or code == 401 then
        -- revogado, vencido (app em "Teste": 7 dias) ou trocado: precisa entrar de novo
        s.refresh_token, s.access_token, s.expires_at = nil, nil, nil
        self.saveState(s)
        return nil, M.AUTH
    end
    return nil, t.error_description or t.error or ("HTTP " .. tostring(code))
end

--- Chamada à API com o token; num 401, renova uma vez e tenta de novo.
function Drive:api(req, retried)
    local tok, err = self:token()
    if not tok then return nil, err end
    req.headers = req.headers or {}
    req.headers["Authorization"] = "Bearer " .. tok
    local code, body = self.http(req)
    if code == 401 and not retried then
        self.state.access_token, self.state.expires_at = nil, nil
        return self:api(req, true)
    end
    if code == 401 then return nil, M.AUTH end
    return code, body
end

-- -------------------------------------------------------------------- arquivos
local function tagged(extra)
    return "trashed=false and appProperties has { key='app' and value='" .. M.APP_TAG .. "' } and " .. extra
end

function Drive:list(q)
    local code, body = self:api{
        method = "GET",
        url = M.FILES .. "?spaces=drive&fields=files(id,name)&orderBy=modifiedTime%20desc&pageSize=100&q=" .. urlencode(q),
    }
    if not code then return nil, body end
    if code ~= 200 then return nil, "Drive list " .. tostring(code) end
    return self:json(body).files or {}
end

function Drive:fileId()
    if self.state.file_id then return self.state.file_id end
    local files, err = self:list(tagged("name='" .. M.DATA_FILE .. "'"))
    if not files then return nil, err end
    if files[1] then
        self.state.file_id = files[1].id
        self.saveState(self.state)
    end
    return self.state.file_id or false
end

function Drive:folderId()
    if self.state.folder_id then return self.state.folder_id end
    local found, err = self:list(tagged("mimeType='application/vnd.google-apps.folder'"))
    if not found then return nil, err end
    if found[1] then
        self.state.folder_id = found[1].id
    else
        local code, body = self:api{
            method = "POST",
            url = M.FILES .. "?fields=id",
            headers = { ["Content-Type"] = "application/json" },
            body = self.encode({ name = M.FOLDER, mimeType = "application/vnd.google-apps.folder",
                appProperties = { app = M.APP_TAG } }),
        }
        if not code then return nil, body end
        if code ~= 200 then return nil, "Drive folder " .. tostring(code) end
        self.state.folder_id = self:json(body).id
    end
    self.saveState(self.state)
    return self.state.folder_id
end

--- O texto do bukvar.json do Drive; false se ainda não existe; nil e o erro se falhou.
function Drive:pull()
    local id, err = self:fileId()
    if id == nil then return nil, err end
    if not id then return false end
    local code, body = self:api{ method = "GET", url = M.FILES .. "/" .. id .. "?alt=media" }
    if not code then return nil, body end
    if code == 404 then
        self.state.file_id = nil
        self.saveState(self.state)
        return false
    end
    if code ~= 200 then return nil, "Drive read " .. tostring(code) end
    return body
end

--- Grava o texto no bukvar.json do Drive (cria o arquivo, e a pasta, no primeiro uso).
function Drive:push(text)
    local id, err = self:fileId()
    if id == nil then return nil, err end
    if id then
        local code, body = self:api{
            method = "PATCH",
            url = M.UPLOAD .. "/" .. id .. "?uploadType=media",
            headers = { ["Content-Type"] = "application/json" },
            body = text,
        }
        if not code then return nil, body end
        if code == 200 then return true end
        if code ~= 404 then return nil, "Drive write " .. tostring(code) end
        self.state.file_id = nil -- apagado no Drive: cria de novo
    end
    local parent, ferr = self:folderId()
    if not parent then return nil, ferr end
    local boundary = "bukvar" .. tostring(self.now())
    local meta = self.encode({ name = M.DATA_FILE, mimeType = "application/json", parents = { parent },
        appProperties = { app = M.APP_TAG } })
    local body = table.concat({
        "--" .. boundary, "Content-Type: application/json; charset=UTF-8", "", meta,
        "--" .. boundary, "Content-Type: application/json", "", text,
        "--" .. boundary .. "--", "",
    }, "\r\n")
    local code, rbody = self:api{
        method = "POST",
        url = M.UPLOAD .. "?uploadType=multipart&fields=id",
        headers = { ["Content-Type"] = "multipart/related; boundary=" .. boundary },
        body = body,
    }
    if not code then return nil, rbody end
    if code ~= 200 then return nil, "Drive create " .. tostring(code) end
    self.state.file_id = self:json(rbody).id
    self.saveState(self.state)
    return true
end

M.Drive = Drive
return M
