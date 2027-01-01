--[[--
Palavras salvas no KOReader: o botão "★ Salvar no Bukvar" no popup do dicionário e a lista "Palavras salvas".
Acrescenta métodos à classe do plugin; as regras (formato, duplicata, frase) estão em bukvar_store.lua.

@module bukvar_words
]]

local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local Store = require("bukvar_store")
local Dict = require("bukvar_dict")

local DICT_NAME = "Bukvar"

local function codec()
    local rapidjson = require("rapidjson")
    return {
        decode = rapidjson.decode,
        encode = function(t) return rapidjson.encode(t) end,
        null = rapidjson.null,
        object = rapidjson.object,
    }
end

local function nowMs()
    return os.time() * 1000
end

return function(Bukvar)
    Bukvar.codec = codec

    function Bukvar.dataPath()
        return Bukvar.dataDir() .. "/bukvar.json"
    end

    function Bukvar.loadData()
        require("util").makePath(Bukvar.dataDir())
        return Store.load(Bukvar.dataPath(), codec())
    end

    --- Lê, muda e grava o bukvar.json. Devolve o que `change` devolver, ou nil e o erro.
    function Bukvar.updateData(change)
        require("util").makePath(Bukvar.dataDir())
        local changed = false
        local a, b = Store.update(Bukvar.dataPath(), codec(), function(d)
            changed = true
            return change(d)
        end)
        -- gravou (o erro de gravação volta como nil e mensagem): vai para o Drive na próxima sincronização
        if changed and not (a == nil and type(b) == "string") and Bukvar.markDirty then Bukvar.markDirty() end
        return a, b
    end

    -- --------------------------------------------------------- botão no popup
    function Bukvar:registerSaveButton()
        local rd = self.ui and self.ui.dictionary
        if not rd or type(rd.addToDictButtons) ~= "function" then return end
        rd:addToDictButtons({
            id = "bukvar_save",
            conditional = true, -- só aparece com resultado do Bukvar; não entra na personalização de botões
            -- o KOReader também chama text_func/show_func sem o popup (ao montar a lista de botões)
            text_func = function(popup)
                return popup and popup._bukvar_saved and _("★ Salva no Bukvar") or _("★ Salvar no Bukvar")
            end,
            show_func = function(popup)
                if not popup or not self:isEnabled() then return false end
                for _, r in ipairs(popup.results or {}) do
                    if r.dict == DICT_NAME then return not r.bukvar_in_deck end
                end
                return false
            end,
            callback = function(popup) self:saveFromPopup(popup) end,
        })
    end

    --- A frase em volta da palavra selecionada no livro (nil fora do leitor ou sem seleção).
    function Bukvar:selectedSentence(word)
        local hl = self.ui and self.ui.highlight
        if not hl or not hl.selected_text or type(hl.getSelectedWordContext) ~= "function" then return nil end
        local ok, before, after = pcall(hl.getSelectedWordContext, hl, 30)
        if not ok or (not before and not after) then return nil end
        local s = Store.sentenceAround(before, word, after)
        return s ~= "" and s or nil
    end

    function Bukvar:saveFromPopup(popup)
        local word
        for _, r in ipairs(popup.results or {}) do
            if r.dict == DICT_NAME then word = r.word end
        end
        word = word or popup.word
        local dict = Bukvar.getDict()
        if not word or not dict then return end
        local ok, r = pcall(dict.lookup, dict, word)
        if not ok then
            logger.warn("bukvar: erro na busca ao salvar", r)
            return
        end
        local sentence = self:selectedSentence(word)
        local page = self.ui and self.ui.document and type(self.ui.getCurrentPage) == "function"
            and self.ui:getCurrentPage() or nil
        local id, dup = Bukvar.updateData(function(d)
            return Store.saveWord(d, Store.wordFromLookup(d, word, r, sentence, page, nil), nowMs())
        end)
        if not id then
            UIManager:show(InfoMessage:new{ text = T(_("Não deu para salvar a palavra:\n%1"), tostring(dup)) })
            return
        end
        popup._bukvar_saved = true
        if self.refreshMarks then self:refreshMarks() end -- a palavra passa a ser sublinhada na página
        local Notification = require("ui/widget/notification")
        UIManager:show(Notification:new{
            text = dup and _("Essa palavra já estava salva") or _("Palavra salva ★ — já virou flashcard"),
        })
        local bt = popup.button_table
        local b = bt and bt.button_by_id and bt.button_by_id["bukvar_save"]
        if b then
            b:setText(_("★ Salva no Bukvar"), b.width)
            UIManager:setDirty(popup, function() return "ui", b.dimen end)
        end
    end

    -- ------------------------------------------------------ frases
    --- Tradução RU→PT pelo tradutor do KOReader (online), só com o Wi-Fi já ligado; nil sem rede ou se falhar.
    function Bukvar.translateSentence(text)
        local NetworkMgr = require("ui/network/manager")
        if not (NetworkMgr:isWifiOn() and NetworkMgr:isConnected()) then return nil end
        local ok, res = pcall(function() return require("ui/translator"):translate(text, "pt", "ru") end)
        if ok and type(res) == "string" and res ~= "" then return res end
        logger.warn("bukvar: tradução da frase", res)
        return nil
    end

    --- Salva o trecho selecionado como cartão de frase. Devolve o id e se já existia (ou nil e o erro).
    function Bukvar:saveSentence(text)
        text = Store.cleanSentence(text)
        if text == "" or not Dict.hasCyr(text) then
            UIManager:show(InfoMessage:new{ text = _("Selecione um trecho em russo para salvar como frase.") })
            return nil
        end
        local page = self.ui and self.ui.document and type(self.ui.getCurrentPage) == "function"
            and self.ui:getCurrentPage() or nil
        local pt = Bukvar.translateSentence(text)
        local id, dup = Bukvar.updateData(function(d)
            return Store.saveSentence(d, text, pt, page, nil, nowMs())
        end)
        local Notification = require("ui/widget/notification")
        if not id then
            UIManager:show(InfoMessage:new{ text = T(_("Não deu para salvar a frase:\n%1"), tostring(dup)) })
            return nil, dup
        end
        UIManager:show(Notification:new{
            text = dup and _("Essa frase já estava salva")
                or pt and _("Frase salva ★ — já virou flashcard")
                or _("Frase salva ★ — a tradução vem quando o celular sincronizar"),
        })
        return id, dup
    end

    --- "★ Frase no Bukvar" no menu do trecho selecionado (Copiar, Destacar, Traduzir…).
    function Bukvar:registerSentenceButton()
        local hl = self.ui and self.ui.highlight
        if not hl or type(hl.addToHighlightDialog) ~= "function" then return end
        local plugin = self
        hl:addToHighlightDialog("12_bukvar_sentence", function(this)
            return {
                text = _("★ Frase no Bukvar"),
                callback = function()
                    local util = require("util")
                    local text = this.selected_text and this.selected_text.text or ""
                    if util.cleanupSelectedText then text = util.cleanupSelectedText(text) end
                    this:onClose()
                    plugin:saveSentence(text)
                end,
            }
        end)
    end

    -- ------------------------------------------------------ palavras salvas
    function Bukvar.countWords()
        local d = Bukvar.loadData()
        return d and #Store.liveWords(d) or 0
    end

    local function itemText(w)
        if w.kind == "sentence" then
            local t = w.sentence or w.lemma
            if #t > 90 then t = t:sub(1, 87):gsub("[\128-\191]+$", ""):gsub("[\192-\255]$", "") .. "…" end
            return "❝ " .. t
        end
        local head = w.stressed or w.lemma
        if w.meaning and w.meaning ~= "" then head = head .. " — " .. w.meaning end
        return head
    end

    local function wordItems(menu_ref)
        local d, err = Bukvar.loadData()
        if not d then return { { text = T(_("Não deu para ler o bukvar.json: %1"), err) } } end
        local items = {}
        for _, w in ipairs(Store.liveWords(d)) do
            items[#items + 1] = {
                text = itemText(w),
                callback = function()
                    local details = itemText(w)
                    if w.kind == "sentence" then
                        details = w.sentence or w.lemma
                    elseif w.sentence then
                        details = details .. "\n\n" .. w.sentence
                    end
                    if w.sentencePt then details = details .. "\n" .. w.sentencePt end
                    UIManager:show(ConfirmBox:new{
                        text = details,
                        ok_text = _("Apagar"),
                        cancel_text = _("Fechar"),
                        ok_callback = function()
                            Bukvar.updateData(function(dd) return Store.deleteWord(dd, w.id, nowMs()) end)
                            if menu_ref.menu then menu_ref.menu:switchItemTable(nil, wordItems(menu_ref)) end
                        end,
                    })
                end,
            }
        end
        if #items == 0 then
            items[1] = { text = _("Nenhuma palavra salva ainda. Toque numa palavra russa e use ★ Salvar no Bukvar.") }
        end
        return items
    end

    function Bukvar:showSavedWords()
        local Menu = require("ui/widget/menu")
        local ref = {}
        ref.menu = Menu:new{
            title = _("Bukvar: palavras salvas"),
            item_table = wordItems(ref),
            is_borderless = true,
            is_popout = false,
            covers_fullscreen = true,
        }
        UIManager:show(ref.menu)
    end

    function Bukvar:savedWordsMenuItem()
        return {
            text_func = function() return T(_("Palavras salvas (%1)"), Bukvar.countWords()) end,
            callback = function() self:showSavedWords() end,
        }
    end

end
