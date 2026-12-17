--[[--
Palavras do baralho sublinhadas na página, no leitor: acha as palavras visíveis (EPUB/FB2/HTML pelo CRE; PDF e
DjVu pelas caixas de texto da página), casa com o baralho (bukvar_marks.lua) e desenha um traço embaixo, como módulo
do ReaderView (pintado em toda repintura, depois do texto e dos destaques; nada é gravado nas anotações do livro).

Traço: pontilhado para as palavras novas ou em aprendizado, contínuo e cinza para as em revisão; as já aprendidas
(intervalo ≥ 21 dias) ficam sem traço.

@module bukvar_marksui
]]

local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local Marks = require("bukvar_marks")

local SETTING = "bukvar_marks_enabled"
-- limite de palavras por tela (uma página tem centenas; isso só evita laço sem fim num documento estranho)
local MAX_WORDS = 5000

local function nowMs() return os.time() * 1000 end

-- O baralho é lido uma vez e relido quando o bukvar.json muda (salvar, revisar, sincronizar).
local deckState = { stamp = nil, deck = {}, matcher = nil, conn = nil }

return function(Bukvar)
    function Bukvar:marksEnabled()
        return G_reader_settings:nilOrTrue(SETTING)
    end

    --- O baralho atual e o Matcher (nil sem dicionário).
    function Bukvar.marksDeck()
        local dict = Bukvar.getDict()
        local conn = dict and dict.conn
        if not conn then return nil end
        local attr = lfs.attributes(Bukvar.dataPath())
        local stamp = attr and (attr.modification .. ":" .. attr.size) or "none"
        if deckState.matcher and deckState.conn == conn and deckState.stamp == stamp then
            return deckState.deck, deckState.matcher
        end
        local ok, d = pcall(Bukvar.loadData)
        if not ok or type(d) ~= "table" then
            logger.warn("bukvar: sublinhado sem baralho", d)
            return nil
        end
        if deckState.conn ~= conn then
            deckState.matcher, deckState.conn = Marks.newMatcher(conn), conn
        end
        deckState.deck = Marks.deckIndex(d.words)
        local okM, err = pcall(deckState.matcher.setDeck, deckState.matcher, deckState.deck)
        if not okM then
            logger.warn("bukvar: erro ao carregar as formas do baralho", err)
            deckState.matcher = nil
            return nil
        end
        deckState.stamp = stamp
        return deckState.deck, deckState.matcher
    end

    --- O cartão do baralho para uma das chaves (lemas de uma busca), ou nil.
    function Bukvar.deckWord(keys)
        local deck = Bukvar.marksDeck()
        if not deck then return nil end
        for _, k in ipairs(keys) do
            if deck[k] then return deck[k].word end
        end
    end

    function Bukvar.deckStatus(keys)
        local w = Bukvar.deckWord(keys)
        return w and Marks.status(w, nowMs())
    end

    -- ------------------------------------------------------------------ varredura
    -- CRE: de palavra em palavra a partir do topo da tela; devolve { {pos0, pos1, cat} } das que são do baralho.
    function Bukvar:scanCre(matcher, deck)
        local doc = self.ui.document
        local cre = doc._document
        local scroll = self.view.view_mode ~= "page"
        local top = doc:getCurrentPos()
        local bottom = top + self.ui.dimen.h * ((not scroll and doc:getVisiblePageCount() > 1) and 2 or 1)
        local function visible(xp)
            if scroll then
                local p = doc:getPosFromXPointer(xp)
                return p and p < bottom
            end
            return cre:isXPointerInCurrentPage(xp)
        end
        local hits = {}
        local top_xp = cre:getXPointer()
        -- começa pela palavra do próprio topo (getNextVisibleWordStart iria para a seguinte)
        local ws = cre:getNextVisibleWordEnd(top_xp)
        ws = ws and cre:getPrevVisibleWordStart(ws)
        if not ws or not visible(ws) then ws = cre:getNextVisibleWordStart(top_xp) end
        local n, seen = 0, {}
        while ws and n < MAX_WORDS and not seen[ws] and visible(ws) do
            n = n + 1
            seen[ws] = true
            local we = cre:getNextVisibleWordEnd(ws)
            if not we then break end
            local text = cre:getTextFromXPointers(ws, we, false)
            local e = matcher:match(text)
            if e then hits[#hits + 1] = { pos0 = ws, pos1 = we, cat = e.cat, text = text } end
            ws = cre:getNextVisibleWordStart(we)
        end
        return hits
    end

    -- PDF/DjVu com refluxo (text_wrap): o que está na tela é a página refeita pelo k2pdfopt. Levar a caixa da palavra
    -- da página original para lá é só aproximado (o traço caía na palavra vizinha ou pegava a linha inteira). Então,
    -- para cada palavra do baralho: leva o centro dela para a página refeita, pega as palavras da tela mais perto
    -- dali e pergunta ao KOReader qual palavra do texto é cada uma (getWordFromPosition, o mesmo do toque na
    -- palavra) até achar a mesma. O traço fica na caixa da palavra na tela. A conversão erra na horizontal (às vezes
    -- a palavra está no outro canto da linha), quase nunca de linha: por isso a distância vertical pesa muito mais e
    -- a busca percorre a linha antes das outras. Só as palavras do baralho custam consultas (~1 ms cada no PC):
    -- perguntar por todas as da página levava quase 1 s.
    local CANDIDATES = 16
    function Bukvar:scanReflowedPage(matcher, page)
        local doc = self.ui.document
        local kopt = doc.koptinterface
        local screenBoxes = {}
        for _, line in ipairs(kopt:getReflowedTextBoxesFromScratch(doc, page) or {}) do
            for _, b in ipairs(line) do screenBoxes[#screenBoxes + 1] = b end
        end
        local wordAt = {}  -- índice da caixa na tela → palavra do texto (consulta guardada)
        local function wordOf(i)
            if wordAt[i] == nil then
                local b = screenBoxes[i]
                local ok, wb = pcall(doc.getWordFromPosition, doc,
                    { x = (b.x0 + b.x1) / 2, y = (b.y0 + b.y1) / 2, page = page })
                wordAt[i] = ok and wb and wb.word or false
            end
            return wordAt[i]
        end
        local used, hits = {}, {}
        for _, line in ipairs(doc:getTextBoxes(page) or {}) do
            for _, w in ipairs(line) do
                local e = w.word and matcher:match(w.word)
                if e then
                    local ok, r = pcall(kopt.nativeToReflowPosTransform, kopt, doc, page,
                        { x = (w.x0 + w.x1) / 2, y = (w.y0 + w.y1) / 2, page = page })
                    if ok and r and r.x then
                        -- as CANDIDATES caixas mais perto, em ordem (sem ordenar a página inteira)
                        local near = {}
                        for i, b in ipairs(screenBoxes) do
                            if not used[i] then
                                local dx = math.max(b.x0 - r.x, 0, r.x - b.x1)
                                local dy = math.max(b.y0 - r.y, 0, r.y - b.y1)
                                local d = dx * dx + 10000 * dy * dy
                                if #near < CANDIDATES or d < near[#near].d then
                                    local k = #near < CANDIDATES and #near + 1 or #near
                                    while k > 1 and near[k - 1].d > d do near[k] = near[k - 1]; k = k - 1 end
                                    near[k] = { i = i, d = d }
                                end
                            end
                        end
                        for k = 1, math.min(CANDIDATES, #near) do
                            local i = near[k].i
                            if wordOf(i) == w.word then
                                used[i] = true
                                local b = screenBoxes[i]
                                hits[#hits + 1] = {
                                    rects = { Geom:new{ x = b.x0, y = b.y0, w = b.x1 - b.x0, h = b.y1 - b.y0 } },
                                    cat = e.cat, text = w.word,
                                }
                                break
                            end
                        end
                    end
                end
            end
        end
        return hits
    end

    -- PDF/DjVu: as palavras da página com as caixas em coordenadas da página (uma palavra pode ter mais de uma).
    function Bukvar:scanPage(matcher, page)
        local doc = self.ui.document
        if doc.configurable and doc.configurable.text_wrap == 1 and doc.koptinterface
            and doc.koptinterface.getReflowedTextBoxesFromScratch then
            return self:scanReflowedPage(matcher, page)
        end
        local hits = {}
        local lines = doc:getTextBoxes(page) or {}
        for _, line in ipairs(lines) do
            for _, w in ipairs(line) do
                local e = w.word and matcher:match(w.word)
                if e then
                    hits[#hits + 1] = {
                        rects = { Geom:new{ x = w.x0, y = w.y0, w = w.x1 - w.x0, h = w.y1 - w.y0 } },
                        cat = e.cat, text = w.word,
                    }
                end
            end
        end
        return hits
    end

    -- ------------------------------------------------------------------ desenho
    local function underline(bb, x, y, r, cat, drop)
        local ly = y + r.y + r.h - 1 + drop
        if cat == "learning" then
            local dash, gap = Screen:scaleBySize(3), Screen:scaleBySize(2)
            local thick = math.max(2, Screen:scaleBySize(1.5))
            for i = 0, r.w - 1, dash + gap do
                bb:paintRect(x + r.x + i, ly, math.min(dash, r.w - i), thick, Blitbuffer.COLOR_BLACK)
            end
        elseif cat == "young" then
            bb:paintRect(x + r.x, ly, r.w, math.max(1, Screen:scaleBySize(1)), Blitbuffer.COLOR_DARK_GRAY)
        end
    end

    function Bukvar:marksKey(page)
        if self.ui.rolling then
            return table.concat({ tostring(self.ui.document._document:getXPointer()), self.view.view_mode,
                tostring(deckState.stamp) }, "|")
        end
        local conf = self.ui.document.configurable or {}
        local parts = { page, tostring(conf.text_wrap), tostring(deckState.stamp) }
        if conf.text_wrap == 1 then
            -- no refluxo a página refeita muda com fonte, margens, espaçamento, colunas...: entram todos na chave
            local names = {}
            for k, v in pairs(conf) do
                if type(v) ~= "table" and type(v) ~= "function" then names[#names + 1] = k .. "=" .. tostring(v) end
            end
            table.sort(names)
            parts[#parts + 1] = table.concat(names, ",")
            parts[#parts + 1] = tostring(self.ui.dimen.w) .. "x" .. tostring(self.ui.dimen.h)
        end
        return table.concat(parts, "|")
    end

    function Bukvar:paintMarks(bb, x, y)
        if not self:marksEnabled() then return end
        local deck, matcher = Bukvar.marksDeck()
        if not deck or not next(deck) then return end
        local m = self.marks
        if self.ui.rolling then
            local key = self:marksKey()
            if m.key ~= key then
                local ok, hits = pcall(self.scanCre, self, matcher, deck)
                if not ok then logger.warn("bukvar: erro ao varrer a página", hits); hits = {} end
                m.key, m.hits = key, hits
            end
            local doc = self.ui.document
            for _, h in ipairs(m.hits) do
                for _, r in ipairs(doc:getScreenBoxesFromPositions(h.pos0, h.pos1, true)) do
                    if r.h ~= 0 then underline(bb, x, y, r, h.cat, 0) end
                end
            end
        else
            -- as caixas do PDF são justas: o traço desce um pouco para não encostar no у, р, д
            local drop = Screen:scaleBySize(2)
            for _, page in ipairs(self.view:getCurrentPageList()) do
                local key = self:marksKey(page)
                if m.pages[page] == nil or m.pages[page].key ~= key then
                    local ok, hits = pcall(self.scanPage, self, matcher, page)
                    if not ok then logger.warn("bukvar: erro ao varrer a página", page, hits); hits = {} end
                    m.pages[page] = { key = key, hits = hits }
                end
                for _, h in ipairs(m.pages[page].hits) do
                    for _, rect in ipairs(h.rects) do
                        local r = self.view:pageToScreenTransform(page, rect)
                        if r then underline(bb, x, y, r, h.cat, drop) end
                    end
                end
            end
        end
    end

    --- Chamado no init do plugin, no leitor.
    function Bukvar:initMarks()
        if not (self.ui and self.ui.view and self.ui.document) then return end
        self.marks = { key = nil, hits = {}, pages = {} }
        local plugin = self
        self.ui.view:registerViewModule("bukvar_marks", {
            paintTo = function(_, bb, x, y)
                local ok, err = pcall(plugin.paintMarks, plugin, bb, x, y)
                if not ok then logger.warn("bukvar: erro ao sublinhar", err) end
            end,
        })
    end

    -- o CRE repagina (fonte, margens, tamanho da tela): as posições guardadas não valem mais
    function Bukvar:onDocumentRerendered()
        if self.marks then self.marks.key, self.marks.pages = nil, {} end
    end
    Bukvar.onUpdatePos = Bukvar.onDocumentRerendered

    --- Redesenha a página (depois de salvar uma palavra, por exemplo).
    function Bukvar:refreshMarks()
        if self.marks and self.ui and self.ui.view and self.ui.view.dialog then
            UIManager:setDirty(self.ui.view.dialog, "ui")
        end
    end

    function Bukvar:marksMenuItem()
        return {
            text = _("Sublinhar palavras do baralho"),
            help_text = _("Nas páginas, as palavras que estão no seu baralho aparecem sublinhadas, em qualquer forma: pontilhado para as novas e as que você está aprendendo, traço cinza para as em revisão. As já aprendidas ficam sem traço."),
            checked_func = function() return self:marksEnabled() end,
            callback = function()
                G_reader_settings:saveSetting(SETTING, not self:marksEnabled())
                self:refreshMarks()
            end,
        }
    end
end
