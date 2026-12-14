--[[--
Atualização automática do Bukvar dentro do KOReader: o plugin (Releases de bukvar.koplugin) e o dicionário
(Release do app). Acrescenta métodos à classe do plugin; a lógica pura está em bukvar_update.lua.

- Uma vez por dia, se o Wi-Fi já estiver ligado (nunca liga sozinho), procura uma versão nova do plugin e
  confere se o dicionário instalado é o que esta versão espera. Pergunta antes de baixar qualquer coisa.
- No menu: "Procurar atualização agora" (liga o Wi-Fi se precisar) e "Baixar o dicionário".
- Instalações de desenvolvimento (com .git ou versão "dev") nunca são trocadas.

@module bukvar_updater
]]

local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local T = ffiUtil.template

local Update = require("bukvar_update")

local SETTING_AUTO = "bukvar_auto_update"
local SETTING_LAST = "bukvar_update_last_check"
local DICT_ZIP_SIZE = "44 MB"

local auto_checked = false -- uma checagem automática por execução (o plugin existe no leitor e no gerenciador)

local function info(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

--- GET em `url`. Sem `file`, devolve o corpo; com `file`, grava nele (com `progress(bytes)` opcional).
local function httpGet(url, file, progress, total_timeout)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    local body, sink = {}, nil
    if file then
        local handle, err = io.open(file, "wb")
        if not handle then return nil, err end
        socketutil:set_timeout(socketutil.FILE_BLOCK_TIMEOUT, total_timeout or socketutil.FILE_TOTAL_TIMEOUT)
        sink = socketutil.file_sink(handle)
        if progress then sink = socketutil.chainSinkWithProgressCallback(sink, progress) end
    else
        socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
        sink = ltn12.sink.table(body)
    end
    local ok, code, headers, status = pcall(function()
        return socket.skip(1, http.request{
            url = url,
            sink = sink,
            headers = { ["User-Agent"] = "bukvar.koplugin" },
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, tostring(code) end
    if code ~= 200 then return nil, tostring(status or code) end
    return table.concat(body), headers
end

--- Para onde `url` redireciona (sem seguir), ou nil e o erro.
local function redirectTarget(url)
    local http = require("socket.http")
    local ltn12 = require("ltn12")
    local socket = require("socket")
    local socketutil = require("socketutil")
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local ok, code, headers, status = pcall(function()
        return socket.skip(1, http.request{
            url = url, method = "HEAD", redirect = false, sink = ltn12.sink.null(),
            headers = { ["User-Agent"] = "bukvar.koplugin" },
        })
    end)
    socketutil:reset_timeout()
    if not ok then return nil, tostring(code) end
    if (code == 301 or code == 302) and headers and headers.location then return headers.location end
    return nil, tostring(status or code)
end

return function(Bukvar)
    function Bukvar:isDevInstall()
        return Update.isDevInstall(self.version, lfs.attributes((self.path or "") .. "/.git") ~= nil)
    end

    function Bukvar:autoUpdateEnabled()
        return G_reader_settings:nilOrTrue(SETTING_AUTO)
    end

    --- Chamado no início: agenda a checagem diária, só com o Wi-Fi já ligado.
    function Bukvar:scheduleAutoCheck()
        if auto_checked or self:isDevInstall() or not self:autoUpdateEnabled() then return end
        auto_checked = true
        UIManager:scheduleIn(20, function()
            if not Update.due(G_reader_settings:readSetting(SETTING_LAST), os.time()) then return end
            if not (NetworkMgr:isWifiOn() and NetworkMgr:isConnected()) then return end
            self:checkForUpdate(false)
        end)
    end

    -- ------------------------------------------------------------- plugin
    --- Procura uma versão nova. `manual`: pelo menu (liga o Wi-Fi se preciso e sempre dá uma resposta).
    function Bukvar:checkForUpdate(manual)
        if self:isDevInstall() then
            if manual then
                info(_("Esta é uma instalação de desenvolvimento (cópia do git): atualize com git pull."))
            end
            return
        end
        local run = function()
            local location, err = redirectTarget(Update.LATEST_PAGE)
            G_reader_settings:saveSetting(SETTING_LAST, os.time())
            if not location then
                logger.warn("bukvar: não deu para procurar atualização", err)
                if manual then info(T(_("Não deu para procurar atualização:\n%1"), err)) end
                return
            end
            local new = Update.fromLatestRedirect(location)
            if new and Update.isNewer(new.version, self.version) then
                UIManager:show(ConfirmBox:new{
                    text = T(_("Há uma versão nova do Bukvar: %1 (você tem a %2).\n\nAtualizar agora?"),
                        new.version, self.version),
                    ok_text = _("Atualizar"),
                    cancel_text = _("Depois"),
                    ok_callback = function() self:installUpdate(new) end,
                })
                return
            end
            if not self:checkDictionary(manual) and manual then
                info(T(_("O Bukvar está atualizado (versão %1)."), self.version))
            end
        end
        if manual then NetworkMgr:runWhenOnline(run) else run() end
    end

    --- Baixa o zip do Release, confere e copia os arquivos por cima do plugin; depois pede para reiniciar.
    function Bukvar:installUpdate(new)
        local tmp = Bukvar.dataDir() .. "/update"
        ffiUtil.purgeDir(tmp)
        util.makePath(tmp .. "/new")
        local zip = tmp .. "/" .. Update.ASSET
        local fail = function(msg)
            ffiUtil.purgeDir(tmp)
            info(T(_("A atualização falhou:\n%1\n\nO Bukvar continua na versão %2."), msg, self.version))
        end
        UIManager:show(InfoMessage:new{ text = _("Baixando o Bukvar…"), timeout = 2 })
        UIManager:forceRePaint()
        local okGet, err = httpGet(new.url, zip)
        if not okGet then return fail(err) end

        local Archiver = require("ffi/archiver")
        local arc = Archiver.Reader:new()
        if not arc:open(zip) then return fail(_("zip inválido")) end
        local files, rels = {}, {}
        for entry in arc:iterate() do
            local rel = Update.targetPath(entry.path)
            if rel and entry.mode == "file" then
                files[#files + 1] = { path = entry.path, rel = rel }
                rels[#rels + 1] = rel
            end
        end
        if not Update.looksComplete(rels) then
            arc:close()
            return fail(_("o zip não tem o plugin inteiro"))
        end
        for _, f in ipairs(files) do
            if not arc:extractToPath(f.path, tmp .. "/new/" .. f.rel) then
                arc:close()
                return fail(T(_("não extraiu %1"), f.rel))
            end
        end
        arc:close()
        -- tudo extraído: só agora mexe no plugin instalado
        for _, f in ipairs(files) do
            local dest = self.path .. "/" .. f.rel
            util.makePath(dest:match("^(.*)/[^/]+$"))
            local copyErr = ffiUtil.copyFile(tmp .. "/new/" .. f.rel, dest)
            if copyErr then return fail(tostring(copyErr)) end
        end
        ffiUtil.purgeDir(tmp)
        logger.info("bukvar: atualizado para", new.version)
        UIManager:askForRestart(T(_("O Bukvar foi atualizado para a versão %1. Reiniciar o KOReader agora?"), new.version))
    end

    -- ---------------------------------------------------------- dicionário
    --- Versão do dicionário instalado (meta.version), ou nil se não houver.
    function Bukvar.dictVersion()
        local dict = Bukvar.getDict()
        if not dict then return nil end
        local ok, v = pcall(function()
            local stmt = dict.conn:prepare("SELECT v FROM meta WHERE k = 'version'")
            local row = stmt:step()
            return row and tonumber(row[1])
        end)
        return ok and v or 0
    end

    --- Oferece baixar o dicionário se ele faltar ou for mais velho que o esperado. Devolve true se ofereceu.
    function Bukvar:checkDictionary(manual)
        local v = Bukvar.dictVersion()
        if v and v >= Update.DICT_VERSION then return false end
        local text = v
            and T(_("Há um dicionário novo do Bukvar (versão %1; o seu é a %2). Baixar agora? São %3 (ocupa uns 220 MB)."),
                Update.DICT_VERSION, v, DICT_ZIP_SIZE)
            or T(_("O Bukvar precisa do dicionário. Baixar agora? São %1 (ocupa uns 220 MB)."), DICT_ZIP_SIZE)
        UIManager:show(ConfirmBox:new{
            text = text,
            ok_text = _("Baixar"),
            cancel_text = _("Depois"),
            ok_callback = function() NetworkMgr:runWhenOnline(function() self:downloadDictionary() end) end,
        })
        return true
    end

    function Bukvar:downloadDictionary()
        local dir = Bukvar.dataDir()
        util.makePath(dir)
        local usage = util.diskUsage(dir)
        if usage.available and usage.available < 300 * 1024 * 1024 then
            info(T(_("Pouco espaço livre (%1). O dicionário precisa de uns 300 MB durante a instalação."),
                util.getFriendlySize(usage.available)))
            return
        end
        local zip = dir .. "/bukvar-dict.zip"
        local ProgressbarDialog = require("ui/widget/progressbardialog")
        local bar = ProgressbarDialog:new{
            title = _("Baixando o dicionário do Bukvar"),
            subtitle = DICT_ZIP_SIZE,
            progress_max = 43 * 1024 * 1024,
        }
        bar:show()
        UIManager:forceRePaint()
        local ok, err = httpGet(Update.DICT_URL, zip, function(n) bar:reportProgress(n) end, 30 * 60)
        bar:close()
        if not ok then
            os.remove(zip)
            info(T(_("O download do dicionário falhou:\n%1"), err))
            return
        end
        UIManager:show(InfoMessage:new{ text = _("Instalando o dicionário…"), timeout = 2 })
        UIManager:forceRePaint()
        local Archiver = require("ffi/archiver")
        local arc = Archiver.Reader:new()
        local tmp = Bukvar.dictPath() .. ".novo"
        local extracted = false
        if arc:open(zip) then
            -- o Archiver só acha uma entrada pelo nome depois de passar pela lista
            for entry in arc:iterate() do
                if entry.path == "bukvar-dict.sqlite" then break end
            end
            extracted = arc:extractToPath("bukvar-dict.sqlite", tmp)
        end
        arc:close()
        os.remove(zip)
        if not extracted then
            os.remove(tmp)
            info(_("O dicionário baixado não abriu. Tente de novo mais tarde."))
            return
        end
        Bukvar.closeDict()
        os.remove(Bukvar.dictPath())
        local renamed, renameErr = os.rename(tmp, Bukvar.dictPath())
        if not renamed then
            info(T(_("Não deu para instalar o dicionário:\n%1"), renameErr))
            return
        end
        info(T(_("Dicionário do Bukvar instalado (versão %1)."), Bukvar.dictVersion() or "?"))
    end

    -- ---------------------------------------------------------------- menu
    function Bukvar:updateMenuItems()
        return {
            {
                text_func = function()
                    return T(_("Procurar atualização agora (versão %1)"), self.version or "?")
                end,
                keep_menu_open = true,
                callback = function() self:checkForUpdate(true) end,
            },
            {
                text = _("Procurar atualizações sozinho (uma vez por dia, com Wi-Fi)"),
                checked_func = function() return self:autoUpdateEnabled() end,
                callback = function()
                    G_reader_settings:saveSetting(SETTING_AUTO, not self:autoUpdateEnabled())
                end,
            },
            {
                text = _("Baixar o dicionário de novo"),
                keep_menu_open = true,
                callback = function()
                    NetworkMgr:runWhenOnline(function() self:downloadDictionary() end)
                end,
            },
        }
    end
end
