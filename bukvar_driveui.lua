--[[--
Sincronização com o Google Drive dentro do KOReader: entrar com um código (sem senha no Kindle), sincronizar
pelo menu e, com o Wi-Fi já ligado, sozinho: logo depois de salvar uma palavra, ao abrir e fechar a revisão,
ao fechar um livro e quando o Kindle vai dormir (estes dois, só se houver mudança pendente). Acrescenta métodos à classe do plugin; a lógica está em bukvar_gdrive.lua e bukvar_sync.lua.

As credenciais do cliente OAuth ("TV e dispositivos de entrada limitada", no mesmo projeto do Google Cloud do
app) vêm de bukvar_google.lua, gerado pelo workflow de release, ou de koreader/bukvar/google.json.

@module bukvar_driveui
]]

local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local GDrive = require("bukvar_gdrive")
local Store = require("bukvar_store")
local Sync = require("bukvar_sync")

local SETTING_AUTO = "bukvar_drive_auto"
local AFTER_SAVE = 1 -- segundos depois de salvar (o aviso "Palavra salva" aparece antes do envio)

local function nowMs() return os.time() * 1000 end

--- Requisição HTTP(S) genérica: {method, url, headers, body} → status, corpo (ou nil e o erro).
local function httpRequest(req)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local out = {}
    local headers = { ["User-Agent"] = "bukvar.koplugin" }
    for k, v in pairs(req.headers or {}) do headers[k] = v end
    if req.body then headers["Content-Length"] = tostring(#req.body) end
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local ok, code = pcall(function()
        return socket.skip(1, http.request{
            url = req.url,
            method = req.method or "GET",
            headers = headers,
            source = req.body and ltn12.source.string(req.body) or nil,
            sink = ltn12.sink.table(out),
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, tostring(code) end
    if type(code) ~= "number" then return nil, tostring(code) end
    return code, table.concat(out)
end

return function(Bukvar)
    Bukvar.httpRequest = httpRequest

    function Bukvar.driveStatePath() return Bukvar.dataDir() .. "/drive.json" end

    --- O cliente OAuth: bukvar_google.lua (do release) ou google.json na pasta de dados.
    function Bukvar.googleClient()
        local ok, c = pcall(require, "bukvar_google")
        if ok and type(c) == "table" and c.client_id and c.client_id ~= "" then return c end
        local f = io.open(Bukvar.dataDir() .. "/google.json", "rb")
        if not f then return nil end
        local s = f:read("*a")
        f:close()
        local okj, t = pcall(Bukvar.codec().decode, s)
        if okj and type(t) == "table" then
            t = t.installed or t -- aceita o JSON baixado do Google Cloud como está
            if t.client_id and t.client_secret then return t end
        end
        return nil
    end

    function Bukvar.loadDriveState()
        local f = io.open(Bukvar.driveStatePath(), "rb")
        if not f then return {} end
        local s = f:read("*a")
        f:close()
        local ok, t = pcall(Bukvar.codec().decode, s)
        return ok and type(t) == "table" and Store.stripNull(t, Bukvar.codec().null) or {}
    end

    function Bukvar.saveDriveState(state)
        require("util").makePath(Bukvar.dataDir())
        local c = Bukvar.codec()
        local path = Bukvar.driveStatePath()
        local f = io.open(path .. ".tmp", "wb")
        if not f then return end
        f:write(c.encode(c.object(state)))
        f:close()
        os.rename(path .. ".tmp", path)
    end

    --- Um Drive novo com o estado do disco (nil se esta versão não tem o cliente OAuth).
    function Bukvar.drive()
        local client = Bukvar.googleClient()
        if not client then return nil end
        local rapidjson = require("rapidjson")
        return GDrive.new{
            http = Bukvar.httpRequest,
            decode = rapidjson.decode,
            encode = rapidjson.encode,
            clientId = client.client_id,
            clientSecret = client.client_secret,
            state = Bukvar.loadDriveState(),
            save = Bukvar.saveDriveState,
        }
    end

    function Bukvar.driveSignedIn()
        return Bukvar.loadDriveState().refresh_token ~= nil
    end

    function Bukvar:driveAuto()
        return G_reader_settings:nilOrTrue(SETTING_AUTO)
    end

    -- ------------------------------------------------------------------ login
    function Bukvar:driveLogin()
        local drive = Bukvar.drive()
        if not drive then
            UIManager:show(InfoMessage:new{ text = _("Esta versão do Bukvar não tem o login do Google configurado.") })
            return
        end
        NetworkMgr:runWhenOnline(function()
            local dev, err = drive:startLogin()
            if not dev then
                UIManager:show(InfoMessage:new{ text = T(_("Não deu para pedir o código ao Google:\n%1"), err) })
                return
            end
            local waiting = true
            local deadline = nowMs() + dev.expires_in * 1000
            local interval = dev.interval
            local url = (dev.verification_url:gsub("^https?://", ""):gsub("^www%.", ""))
            local msg = InfoMessage:new{
                text = T(_("No celular ou no computador, abra\n\n%1\n\ne digite o código\n\n%2\n\nDepois, escolha a sua conta e permita o acesso. Esta janela fecha sozinha.\n\nToque fora para cancelar."),
                    url, dev.user_code),
                dismiss_callback = function() waiting = false end,
            }
            UIManager:show(msg)
            local poll
            poll = function()
                if not waiting then return end
                if nowMs() > deadline then
                    waiting = false
                    UIManager:close(msg)
                    UIManager:show(InfoMessage:new{ text = _("O código venceu. Tente entrar de novo.") })
                    return
                end
                local res, perr = drive:pollLogin(dev.device_code)
                if res == "wait" or res == "slow" then
                    if res == "slow" then interval = interval + 5 end
                    UIManager:scheduleIn(interval, poll)
                    return
                end
                waiting = false
                UIManager:close(msg)
                if res == "ok" then
                    UIManager:show(Notification:new{ text = _("Conectado ao Google Drive") })
                    UIManager:nextTick(function() self:syncNow{ manual = true } end)
                elseif perr == "denied" then
                    UIManager:show(InfoMessage:new{ text = _("O acesso ao Drive foi recusado.") })
                else
                    UIManager:show(InfoMessage:new{ text = T(_("Não deu para entrar:\n%1"), perr) })
                end
            end
            UIManager:scheduleIn(interval, poll)
        end)
    end

    function Bukvar:driveLogout()
        UIManager:show(ConfirmBox:new{
            text = _("Sair da conta do Google?\n\nAs palavras e revisões continuam neste Kindle; só param de ir para o Drive."),
            ok_text = _("Sair"),
            ok_callback = function()
                local drive = Bukvar.drive()
                if drive then drive:signOut() else Bukvar.saveDriveState({}) end
            end,
        })
    end

    -- --------------------------------------------------------------- sincronizar
    --[[--
    Sincroniza agora (bloqueia a tela por alguns segundos). `opts.manual`: liga o Wi-Fi se precisar e mostra o
    resultado; sem ele, só roda com o Wi-Fi já ligado e só avisa se algo chegou. `opts.quiet`: sem nenhuma janela
    (só o aviso de login vencido). Devolve true se sincronizou.
    `opts.done(ok)`: chamada no fim (também quando não roda).
    ]]
    function Bukvar:syncNow(opts)
        opts = opts or {}
        local function finish(ok)
            if opts.done then opts.done(ok) end
            return ok
        end
        if not Bukvar.driveSignedIn() then return finish(false) end
        local online = NetworkMgr:isWifiOn() and NetworkMgr:isConnected()
        if not online then
            if opts.manual then
                NetworkMgr:runWhenOnline(function() self:syncNow{ manual = true, done = opts.done } end)
                return
            end
            return finish(false)
        end
        local busy
        if not opts.quiet then
            busy = InfoMessage:new{ text = _("Sincronizando com o Google Drive…") }
            UIManager:show(busy)
            UIManager:forceRePaint()
        end
        local ok, res, info = pcall(function()
            local drive = Bukvar.drive()
            if not drive then return nil, _("login do Google não configurado") end
            local d, err = Bukvar.loadData()
            if not d then return nil, err end
            local merged, sinfo = Sync.run(drive, d, Bukvar.codec(), nowMs())
            if not merged then return nil, sinfo end
            if sinfo.localChanged then
                local sok, serr = Store.save(Bukvar.dataPath(), merged, Bukvar.codec())
                if not sok then return nil, serr end
            end
            local st = drive.state
            st.last_sync, st.dirty = nowMs(), nil
            Bukvar.saveDriveState(st)
            return true, sinfo
        end)
        if busy then UIManager:close(busy) end
        if not ok or not res then
            local err = ok and info or res
            logger.warn("bukvar: sincronização", err)
            if err == GDrive.AUTH then
                UIManager:show(InfoMessage:new{ text = _("O login do Google venceu. Entre de novo em Bukvar → Google Drive.") })
            elseif opts.manual then
                UIManager:show(InfoMessage:new{ text = T(_("Não deu para sincronizar:\n%1"), tostring(err)) })
            end
            return finish(false)
        end
        local parts = {}
        if info.newWords > 0 then parts[#parts + 1] = T(_("%1 palavras novas"), info.newWords) end
        if info.newReviews > 0 then parts[#parts + 1] = T(_("%1 respostas"), info.newReviews) end
        if #parts > 0 and not opts.quiet then
            UIManager:show(Notification:new{ text = T(_("Drive: chegaram %1"), table.concat(parts, ", ")) })
        elseif opts.manual then
            UIManager:show(Notification:new{ text = _("Sincronizado com o Google Drive") })
        end
        return finish(true)
    end

    --[[--
    Marca que há mudanças para enviar e (salvo com `soon == false`) agenda uma sincronização silenciosa para logo
    depois (AFTER_SAVE segundos), para o aviso da palavra salva aparecer antes.
    ]]
    local soonTask
    function Bukvar.markDirty(soon)
        if not Bukvar.driveSignedIn() then return end
        local st = Bukvar.loadDriveState()
        st.dirty = true
        Bukvar.saveDriveState(st)
        if soon == false then return end
        if soonTask then UIManager:unschedule(soonTask) end
        soonTask = function()
            soonTask = nil
            Bukvar.syncPending(Bukvar)
        end
        UIManager:scheduleIn(Bukvar.AFTER_SAVE or AFTER_SAVE, soonTask)
    end

    --- Sincroniza em silêncio se há mudança pendente, o Wi-Fi está ligado e a revisão não está aberta.
    function Bukvar:syncPending()
        if (Bukvar.review and Bukvar.review.open) or not self:driveAuto() or not Bukvar.driveSignedIn() then return false end
        if not Bukvar.loadDriveState().dirty then return false end
        return self:syncNow{ quiet = true }
    end

    function Bukvar:autoSync(done)
        if self:driveAuto() and Bukvar.driveSignedIn() then return self:syncNow{ done = done } end
        if done then done(false) end
    end

    function Bukvar:onCloseDocument()
        self:syncPending()
    end

    --- O Kindle vai dormir: envia o que estiver pendente (só com o Wi-Fi ligado; senão, fica para a próxima).
    function Bukvar:onSuspend()
        self:syncPending()
    end

    -- ------------------------------------------------------------------- menu
    local function ago(ms)
        if not ms then return _("nunca") end
        local s = math.max(0, os.time() - math.floor(ms / 1000))
        if s < 60 then return _("agora há pouco") end
        if s < 3600 then return T(_("há %1 min"), math.floor(s / 60)) end
        if s < 86400 then return T(_("há %1 h"), math.floor(s / 3600)) end
        return os.date("%d/%m %H:%M", math.floor(ms / 1000))
    end

    function Bukvar:driveMenuItem()
        return {
            text = _("Google Drive (sincronizar com o celular)"),
            sub_item_table_func = function()
                if not Bukvar.googleClient() then
                    return { { text = _("Esta versão não tem o login do Google configurado."), enabled = false } }
                end
                if not Bukvar.driveSignedIn() then
                    return { {
                        text = _("Entrar com o Google (com um código)"),
                        callback = function() self:driveLogin() end,
                    } }
                end
                return {
                    {
                        text_func = function()
                            return T(_("Sincronizar agora (última: %1)"), ago(Bukvar.loadDriveState().last_sync))
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu)
                            self:syncNow{ manual = true, done = function()
                                if touchmenu then touchmenu:updateItems() end
                            end }
                        end,
                    },
                    {
                        text = _("Sincronizar sozinho quando o Wi-Fi estiver ligado"),
                        checked_func = function() return self:driveAuto() end,
                        callback = function() G_reader_settings:saveSetting(SETTING_AUTO, not self:driveAuto()) end,
                    },
                    {
                        text = _("Sair da conta do Google"),
                        callback = function() self:driveLogout() end,
                    },
                }
            end,
        }
    end
end
