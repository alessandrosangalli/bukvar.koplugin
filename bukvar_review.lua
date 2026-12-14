--[[--
Revisão dos flashcards no KOReader: uma tela por cartão, pensada para e-ink (sem animação, botões grandes).
Frente: a palavra com a tônica e a frase do livro com a palavra em negrito. Verso: significado, a forma que
estava no texto e a tradução da frase. Os quatro botões mostram quando o cartão volta; "Desfazer" volta a
última resposta. A fila e o agendador são os do app (bukvar_queue.lua, bukvar_srs.lua).

@module bukvar_review
]]

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local Size = require("ui/size")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local Queue = require("bukvar_queue")
local Store = require("bukvar_store")
local Dict = require("bukvar_dict")

local TAG = { new = _("nova"), learning = _("aprendendo"), relearning = _("reaprendendo"), review = _("revisão") }
local GRADES = { { 1, _("De novo") }, { 2, _("Difícil") }, { 3, _("Bom") }, { 4, _("Fácil") } }

local CSS = [[
body { text-align: center; }
.tag { font-size: 0.8em; color: #333; }
.big { font-size: 2.2em; font-weight: bold; margin: 0.3em 0; }
.sent { font-size: 1.45em; margin: 0.6em 0; }
.ipa { font-size: 1.1em; color: #333; margin-top: -0.2em; }
.ctx { font-size: 1.05em; margin-top: 0.6em; }
.back { margin-top: 1.2em; border-top: 1px solid #000; padding-top: 0.8em; }
.meaning { font-size: 1.25em; }
.note { font-size: 0.85em; color: #333; margin-top: 0.5em; }
.tr { margin-top: 0.6em; font-style: italic; }
.empty { margin-top: 3em; font-size: 1.15em; }
]]

local esc = Dict.esc

--- A frase com a palavra estudada em negrito (como o Marked do app: a forma, sem diferenciar maiúsculas).
local function marked(sentence, form)
    if not form or form == "" then return esc(sentence) end
    local lowS, lowF = Dict.lower(sentence), Dict.lower(form)
    local i = 1
    while true do
        local a, b = lowS:find(lowF, i, true)
        if not a then return esc(sentence) end
        -- só palavra inteira: o vizinho não pode ser letra (ASCII ou cirílica, U+0400–U+04FF: D0–D3 + 1 byte)
        local okBefore = a == 1 or not (sentence:sub(a - 1, a - 1):match("%w")
            or (a > 2 and sentence:sub(a - 2, a - 1):match("^[\208-\211][\128-\191]$")))
        local okAfter = b == #sentence or not (sentence:sub(b + 1, b + 1):match("%w")
            or sentence:sub(b + 1, b + 2):match("^[\208-\211][\128-\191]$"))
        if okBefore and okAfter then
            return esc(sentence:sub(1, a - 1)) .. "<b>" .. esc(sentence:sub(a, b)) .. "</b>" .. esc(sentence:sub(b + 1))
        end
        i = b + 1
    end
end

--[[--
A pronúncia (IPA) da palavra do cartão, pelo dicionário: a mesma do popup (`Dict.view(...).headIpa`). Só vale
se a tônica do dicionário for a do cartão; sem dicionário (ou na versão 1, sem IPA), nil.
]]
local function cardIpa(dict, card)
    if not dict then return nil end
    local ok, ipa = pcall(function()
        local r = dict:lookup(card.lemma)
        local v = Dict.view(card.lemma, r)
        if card.stressed and Dict.lower(v.head) ~= Dict.lower(card.stressed) then return nil end
        return v.headIpa
    end)
    if not ok then
        logger.warn("bukvar: IPA do cartão", ipa)
        return nil
    end
    return ipa
end

--- HTML de um cartão de frase: a frase com as tônicas; no verso, a IPA da frase e a tradução.
local function sentenceHtml(d, card, shown, sound)
    local text = card.sentence or card.lemma
    local h = { '<div class="tag">' .. esc(TAG[card.srs.state] or "") .. " · " .. esc(_("frase")) .. "</div>" }
    h[#h + 1] = '<div class="sent">' .. esc(sound and sound.stressed or text) .. "</div>"
    if shown then
        h[#h + 1] = '<div class="back">'
        if sound and sound.ipa then h[#h + 1] = '<div class="ipa">' .. esc(sound.ipa) .. "</div>" end
        local tr = Store.getMine(d, "sentence", text) or card.sentencePt
        h[#h + 1] = '<div class="meaning">' .. (tr and tr ~= "" and esc(tr)
            or "<i>" .. esc(_("a tradução ainda não chegou (o celular traduz ao sincronizar)")) .. "</i>") .. "</div>"
        h[#h + 1] = "</div>"
    end
    return table.concat(h, "\n")
end

--- A tônica e a IPA de uma frase pelo dicionário (nil sem dicionário).
local function sentenceSound(dict, card)
    if not dict then return nil end
    local ok, res = pcall(dict.stressSentence, dict, card.sentence or card.lemma)
    if not ok then
        logger.warn("bukvar: pronúncia da frase", res)
        return nil
    end
    return res
end

--- HTML do cartão (frente e, se `shown`, verso com a IPA embaixo da palavra).
local function cardHtml(d, card, shown, ipa)
    local h = { '<div class="tag">' .. esc(TAG[card.srs.state] or "") .. "</div>" }
    h[#h + 1] = '<div class="big">' .. esc(card.stressed or card.lemma) .. "</div>"
    if shown and ipa then h[#h + 1] = '<div class="ipa">' .. esc(ipa) .. "</div>" end
    if card.sentence then h[#h + 1] = '<div class="ctx">' .. marked(card.sentence, card.form) .. "</div>" end
    if shown then
        local mine = Store.getMine(d, "word", card.lemma)
        local meaning = mine or card.meaning
        h[#h + 1] = '<div class="back"><div class="meaning">'
            .. (meaning and meaning ~= "" and esc(meaning) or "<i>" .. esc(_("sem significado salvo")) .. "</i>")
            .. (mine and " <small>(" .. esc(_("sua")) .. ")</small>" or "") .. "</div>"
        if card.form and card.form ~= "" and Dict.key(card.form) ~= Dict.key(card.lemma) then
            h[#h + 1] = '<div class="note">' .. T(_("no texto: %1 · dicionário: %2"), esc(card.form), esc(card.lemma)) .. "</div>"
        end
        local sentMine = card.sentence and Store.getMine(d, "sentence", card.sentence)
        local tr = sentMine or card.sentencePt
        if tr and tr ~= "" then h[#h + 1] = '<div class="tr">' .. esc(tr) .. "</div>" end
        h[#h + 1] = "</div>"
    end
    return table.concat(h, "\n")
end

local function nowMs() return os.time() * 1000 end

local ReviewScreen = InputContainer:extend{
    covers_fullscreen = true,
    plugin = nil,
}

function ReviewScreen:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    local d, err = self.plugin.loadData()
    if not d then
        self.error = err
        self.data = Store.emptyData()
    else
        self.data = d
    end
    self.shown = false
    self:build()
end

function ReviewScreen:save()
    local ok, err = Store.save(self.plugin.dataPath(), self.data, self.plugin.codec())
    if not ok then logger.warn("bukvar: não gravou a revisão", err) end
    -- pendente para o Drive (vai ao fechar a revisão; sem Wi-Fi, na próxima sincronização)
    if ok and self.plugin.markDirty then self.plugin.markDirty(false) end
    return ok, err
end

function ReviewScreen:countsText(c)
    return T(_("novas %1 · aprendendo %2 · revisar %3 · feitas hoje %4"), c.new, c.learn, c.review, c.doneToday)
end

function ReviewScreen:build()
    local W, H = self.dimen.w, self.dimen.h
    local now = nowMs()
    local q = Queue.nextCard(self.data, now)
    self.card = q.card
    self.now = now

    local title = TitleBar:new{
        width = W,
        fullscreen = true,
        with_bottom_line = true,
        title = _("Bukvar: revisão"),
        subtitle = self:countsText(q.counts),
        close_callback = function() self:onClose() end,
        show_parent = self,
    }

    local rows
    local body
    if self.error then
        body = '<div class="empty">' .. esc(T(_("Não deu para ler o bukvar.json:\n%1"), self.error)) .. "</div>"
        rows = { { { text = _("Fechar"), callback = function() self:onClose() end } } }
    elseif not self.card then
        local msg = _("Nada para revisar agora.")
        if q.nextDue then
            msg = msg .. "<br/>" .. esc(T(_("O próximo cartão volta em %1."), require("bukvar_srs").fmtWait(math.max(0, q.nextDue - now))))
        elseif q.counts.newTotal > 0 then
            msg = msg .. "<br/>" .. esc(_("O limite de palavras novas de hoje acabou."))
        elseif q.counts.doneToday == 0 then
            msg = msg .. "<br/>" .. esc(_("Salve palavras com ★ Salvar no Bukvar, no popup do dicionário."))
        end
        body = '<div class="empty">' .. msg .. "</div>"
        rows = { {
            { text = _("Desfazer"), callback = function() self:undo() end },
            { text = _("Fechar"), callback = function() self:onClose() end },
        } }
    else
        if self.card.kind == "sentence" then
            -- a pronúncia é calculada uma vez por cartão (frente e verso)
            if self.soundFor ~= self.card.id then
                self.sound, self.soundFor = sentenceSound(self.plugin.getDict(), self.card), self.card.id
            end
            body = sentenceHtml(self.data, self.card, self.shown, self.sound)
        else
            local ipa
            if self.shown then ipa = cardIpa(self.plugin.getDict(), self.card) end
            self.ipa = ipa
            body = cardHtml(self.data, self.card, self.shown, ipa)
        end
        if self.shown then
            local p = Queue.preview(self.data, self.card, now)
            local row = {}
            for _, g in ipairs(GRADES) do
                row[#row + 1] = { text = g[2] .. " · " .. p[g[1]], callback = function() self:grade(g[1]) end }
            end
            rows = { row }
        else
            rows = { { { text = _("Mostrar resposta"), callback = function() self:show() end } } }
        end
        rows[#rows + 1] = {
            { text = _("Desfazer"), callback = function() self:undo() end },
            { text = _("Fechar"), callback = function() self:onClose() end },
        }
    end

    local pad = Size.padding.large
    local buttons = ButtonTable:new{ width = W - 2 * pad, buttons = rows, zero_sep = true, show_parent = self }
    self.buttons = buttons
    local content_h = H - title:getHeight() - buttons:getSize().h - 3 * pad
    local html = ScrollHtmlWidget:new{
        html_body = body,
        css = CSS,
        default_font_size = Screen:scaleBySize(22),
        width = W - 2 * pad,
        height = content_h,
        dialog = self,
    }
    self[1] = FrameContainer:new{
        width = W,
        height = H,
        padding = 0,
        bordersize = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            align = "center",
            title,
            FrameContainer:new{ padding = pad, bordersize = 0, html },
            buttons,
        },
    }
end

function ReviewScreen:refresh()
    self:build()
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

function ReviewScreen:show()
    self.shown = true
    self:refresh()
end

function ReviewScreen:grade(g)
    if not self.card or not self.shown then return end
    Queue.answer(self.data, self.card.id, g, nowMs(), Store.uid)
    self:save()
    self.changed = true
    self.shown = false
    self:refresh()
end

function ReviewScreen:undo()
    local Notification = require("ui/widget/notification")
    if Queue.undo(self.data, nowMs()) then
        self:save()
        self.changed = true
        self.shown = false
        self:refresh()
        UIManager:show(Notification:new{ text = _("Resposta desfeita") })
    else
        UIManager:show(Notification:new{ text = _("Nada para desfazer") })
    end
end

function ReviewScreen:onClose()
    UIManager:close(self, "full")
    if self.plugin.review then self.plugin.review.open = false end
    -- as respostas vão para o Drive (com o Wi-Fi já ligado)
    if self.changed and self.plugin.autoSync then
        UIManager:nextTick(function() self.plugin:autoSync() end)
    end
    return true
end

function ReviewScreen:onShow()
    UIManager:setDirty(self, function() return "full", self.dimen end)
end

return function(Bukvar)
    Bukvar.ReviewScreen = ReviewScreen
    Bukvar.review = { open = false } -- compartilhado entre a classe e as instâncias (o Drive não sincroniza no meio)
    Bukvar.cardIpa = cardIpa

    --- Abre a revisão; com o Drive conectado e o Wi-Fi ligado, sincroniza antes (traz as revisões do celular).
    function Bukvar:showReview()
        if self.autoSync then self:autoSync() end
        local screen = ReviewScreen:new{ plugin = self }
        Bukvar.review.open = true
        UIManager:show(screen)
        return screen
    end

    --- Quantos cartões há para hoje (para o menu).
    function Bukvar.dueCount()
        local d = Bukvar.loadData()
        if not d then return 0 end
        local c = Queue.counts(d, nowMs())
        return c.new + c.learn + c.review
    end

    function Bukvar.newLimit()
        local d = Bukvar.loadData()
        return d and d.settings and d.settings.newLimit or 20
    end

    function Bukvar:reviewMenuItems()
        return {
            {
                text_func = function() return T(_("Revisar flashcards (%1 para agora)"), Bukvar.dueCount()) end,
                callback = function() self:showReview() end,
            },
            {
                text_func = function() return T(_("Palavras novas por dia: %1"), Bukvar.newLimit()) end,
                keep_menu_open = true,
                callback = function(touchmenu)
                    local SpinWidget = require("ui/widget/spinwidget")
                    UIManager:show(SpinWidget:new{
                        title_text = _("Palavras novas por dia"),
                        value = Bukvar.newLimit(),
                        value_min = 0,
                        value_max = 999,
                        value_step = 1,
                        value_hold_step = 10,
                        default_value = 20,
                        callback = function(spin)
                            Bukvar.updateData(function(d)
                                d.settings.newLimit = spin.value
                                d.settings.updated = nowMs()
                                d.updatedAt = nowMs()
                            end)
                            if touchmenu then touchmenu:updateItems() end
                        end,
                    })
                end,
            },
        }
    end
end
