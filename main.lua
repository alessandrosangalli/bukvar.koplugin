--[[--
Bukvar para o KOReader.

Etapa 1 (consulta): ao tocar numa palavra russa, o popup do dicionário do KOReader mostra primeiro o resultado
do Bukvar (tônica da forma, gramática em português, forma de dicionário e sentidos), seguido dos dicionários
instalados. O plugin também passa ao KOReader as formas de dicionário (lemas) da palavra, para os outros
dicionários acharem palavras flexionadas.

O dicionário é o `bukvar-dict.sqlite` do app (Release `dicionario-v2` do repositório bukvar), em
`koreader/bukvar/bukvar-dict.sqlite`. A busca (`bukvar_dict.lua`) é testada contra o app em spec/run.lua.

@module koplugin.bukvar
]]

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local BukvarDict = require("bukvar_dict")

local SETTING_ENABLED = "bukvar_lookup_enabled"
local DICT_NAME = "Bukvar"
local DICT_URL = "https://github.com/alessandrosangalli/bukvar/releases/download/dicionario-v2/bukvar-dict.sqlite.gz"

local Bukvar = WidgetContainer:extend{
    name = "bukvar",
    pretty_name = "Bukvar",
    is_doc_only = false,
}

-- O dicionário é aberto uma vez e compartilhado entre o leitor e o gerenciador de arquivos.
local shared = { dict = nil, path = nil, err = nil }

--- Pasta com bukvar-dict.sqlite e bukvar.json (no Kindle: /mnt/us/koreader/bukvar/).
function Bukvar.dataDir()
    return DataStorage:getDataDir() .. "/bukvar"
end

function Bukvar.dictPath()
    return Bukvar.dataDir() .. "/bukvar-dict.sqlite"
end

local function exists(path)
    return lfs.attributes(path, "mode") == "file"
end

--- Abre o SQLite na primeira busca. Devolve nil (e guarda o erro) se não houver dicionário.
function Bukvar.getDict()
    local path = Bukvar.dictPath()
    if shared.dict and shared.path == path then return shared.dict end
    if not exists(path) then
        shared.err = "missing"
        return nil
    end
    local ok, res = pcall(function()
        local SQ3 = require("lua-ljsqlite3/init")
        local rapidjson = require("rapidjson")
        local conn = SQ3.open(path, "ro")
        return BukvarDict.new(conn, rapidjson.decode)
    end)
    if not ok then
        logger.warn("bukvar: não abriu o dicionário", path, res)
        shared.err = tostring(res)
        return nil
    end
    -- minúsculas com o Unicode inteiro (como o toLowerCase do app)
    local okU, Utf8Proc = pcall(require, "ffi/utf8proc")
    if okU and Utf8Proc and Utf8Proc.lowercase then
        BukvarDict.lower = function(s)
            local ok2, low = pcall(Utf8Proc.lowercase, s, false)
            return ok2 and low or BukvarDict.lowerBasic(s)
        end
    end
    shared.dict, shared.path, shared.err = res, path, nil
    return res
end

--- Fecha o SQLite (antes de trocar o arquivo do dicionário).
function Bukvar.closeDict()
    if shared.dict and shared.dict.conn then pcall(shared.dict.conn.close, shared.dict.conn) end
    shared.dict, shared.path = nil, nil
end

require("bukvar_updater")(Bukvar)
require("bukvar_words")(Bukvar)
require("bukvar_review")(Bukvar)
require("bukvar_driveui")(Bukvar)
require("bukvar_marksui")(Bukvar)

function Bukvar:isEnabled()
    return G_reader_settings:nilOrTrue(SETTING_ENABLED)
end

function Bukvar:init()
    self.ui.menu:registerToMainMenu(self)
    if self.ui.languagesupport then
        self.ui.languagesupport:registerPlugin(self)
    end
    self:patchDictionary()
    self:registerSaveButton()
    self:registerSentenceButton()
    self:initMarks()
    self:onDispatcherRegisterActions()
    self:scheduleAutoCheck()
end

--- Ação para gestos e atalhos: "Bukvar: revisar flashcards".
function Bukvar:onDispatcherRegisterActions()
    local ok, Dispatcher = pcall(require, "dispatcher")
    if not ok then return end
    Dispatcher:registerAction("bukvar_review", {
        category = "none", event = "BukvarReview", title = _("Bukvar: revisar flashcards"), general = true,
    })
end

function Bukvar:onBukvarReview()
    self:showReview()
    return true
end

-- ------------------------------------------------------------ consulta
--- Resultado do Bukvar no formato do ReaderDictionary, ou nil.
function Bukvar:lookupResult(word)
    if not word or not BukvarDict.hasCyr(word) then return nil end
    local dict = Bukvar.getDict()
    if not dict then return nil end
    local ok, r = pcall(dict.lookup, dict, word)
    if not ok then
        logger.warn("bukvar: erro na busca", word, r)
        return nil
    end
    if #r.entries == 0 and #r.analyses == 0 then return nil end
    local html = BukvarDict.html(word, r)
    -- já está no baralho: o estado do cartão no topo
    local keys = { BukvarDict.key(word) }
    for _, a in ipairs(r.analyses) do keys[#keys + 1] = a.lemma end
    local okS, status = pcall(Bukvar.deckStatus, keys)
    local in_deck = okS and status and true or false
    if in_deck then
        html = '<div class="deck">★ ' .. BukvarDict.esc(status) .. "</div>" .. html
    end
    return {
        dict = DICT_NAME,
        word = r.word,
        definition = html,
        -- o ReaderDictionary trata como texto o que não vem de um .ifo HTML e tira as tags:
        -- showDict (abaixo) devolve o HTML antes de mostrar
        bukvar_html = html,
        bukvar_in_deck = in_deck,
        is_html = true,
        css = BukvarDict.CSS,
    }
end

--- Põe o resultado do Bukvar no topo do popup do dicionário (só nesta instância do leitor).
function Bukvar:patchDictionary()
    local rd = self.ui and self.ui.dictionary
    if not rd or rd._bukvar_patched then return end
    if type(rd.startSdcv) ~= "function" or type(rd.showDict) ~= "function" then
        logger.warn("bukvar: ReaderDictionary mudou; consulta do Bukvar desligada")
        return
    end
    rd._bukvar_patched = true
    local plugin = self
    local origStart, origShow = rd.startSdcv, rd.showDict

    rd.startSdcv = function(this, word, dict_names, fuzzy_search)
        local results = origStart(this, word, dict_names, fuzzy_search)
        if not plugin:isEnabled() or (results and results.lookup_cancelled) then return results end
        local ours = plugin:lookupResult(word)
        if not ours then return results end
        if not results or not results[1] or results[1].no_result or results[1].dict == "" then
            return { ours }
        end
        table.insert(results, 1, ours)
        return results
    end

    rd.showDict = function(this, word, results, ...)
        -- Sem nenhum dicionário instalado (ou todos desligados), o ReaderDictionary mostra um aviso direto, sem
        -- passar pelo startSdcv: aqui o Bukvar entra no lugar do aviso.
        if type(results) == "table" and results[1] and results[1].no_result and not results.lookup_cancelled
            and not results[1].lookup_cancelled and plugin:isEnabled() then
            local ours = plugin:lookupResult(word)
            if ours then results = { ours } end
        end
        if type(results) == "table" then
            for _, r in ipairs(results) do
                if r.bukvar_html then
                    r.definition, r.is_html, r.css = r.bukvar_html, true, BukvarDict.CSS
                end
            end
        end
        return origShow(this, word, results, ...)
    end
end

-- ------------------------------------- suporte a idioma: lemas para os outros dicionários
function Bukvar:supportsLanguage(code)
    return code == "ru" or code == "rus" or code == "ru-RU"
end

--- Chamado pelo LanguageSupport antes do sdcv: devolve as formas de dicionário da palavra (книги → книга).
function Bukvar:onWordLookup(args)
    if not self:isEnabled() or not args or not args.text or not BukvarDict.hasCyr(args.text) then return end
    local dict = Bukvar.getDict()
    if not dict then return end
    local ok, r = pcall(dict.lookup, dict, args.text)
    if not ok then return end
    local out, seen = {}, { [BukvarDict.key(args.text)] = true }
    for _, a in ipairs(r.analyses) do
        if not seen[a.lemma] then
            seen[a.lemma] = true
            out[#out + 1] = a.lemma
        end
    end
    if #out > 0 then return out end
end

-- ------------------------------------------------------------------ menu
function Bukvar:dictStatus()
    if Bukvar.getDict() then
        return T(_("Dicionário: %1"), Bukvar.dictPath())
    end
    return T(_("Dicionário não encontrado.\n\nBaixe %1, descompacte e copie bukvar-dict.sqlite para:\n%2"),
        DICT_URL, Bukvar.dictPath())
end

function Bukvar:addToMainMenu(menu_items)
    menu_items.bukvar = {
        text = _("Bukvar"),
        sorting_hint = "more_tools",
        sub_item_table_func = function() return {
            self:reviewMenuItems()[1],
            self:savedWordsMenuItem(),
            self:reviewMenuItems()[2],
            self:driveMenuItem(),
            self:marksMenuItem(),
            {
                text = _("Mostrar o Bukvar no dicionário"),
                checked_func = function() return self:isEnabled() end,
                callback = function()
                    G_reader_settings:saveSetting(SETTING_ENABLED, not self:isEnabled())
                end,
            },
            {
                text = _("Atualizações"),
                sub_item_table_func = function() return self:updateMenuItems() end,
            },
            {
                text = _("Sobre"),
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Bukvar: russo → português.\nToque numa palavra russa para ver tônica, gramática e significado.")
                            .. "\n\n" .. self:dictStatus(),
                    })
                end,
            },
        } end,
    }
end

return Bukvar
