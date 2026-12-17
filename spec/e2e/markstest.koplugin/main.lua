-- Põe três palavras no baralho, abre o livro (HTML ou PDF), confere o que foi sublinhado, salva mais uma palavra e
-- confere de novo; no HTML, também a linha "No seu baralho" no popup.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Screen = require("device").screen
local Store = require("bukvar_store")
local out = os.getenv("BUKVAR_TEST_OUT")
local log = io.open(out .. "/markstest.txt", "a")
local function w(...) log:write(table.concat({ ... }, " "), "\n"); log:flush() end
local Driver = WidgetContainer:extend{ name = "markstest", is_doc_only = true }

local function addWord(plugin, lemma, srs)
    plugin.updateData(function(d)
        local id = Store.saveWord(d, { lemma = lemma, stressed = lemma, meaning = "" }, os.time() * 1000)
        if srs then d.words[id].srs = srs end
        return id
    end)
end

local function dump(ui, tag)
    local reflow = not ui.rolling and ui.document.configurable.text_wrap == 1
    local kind = ui.rolling and "html" or (reflow and "pdf-refluxo" or "pdf")
    local page = not ui.rolling and ui:getCurrentPage()
    local hits = ui.rolling and ui.bukvar.marks.hits or (ui.bukvar.marks.pages[page] or {}).hits or {}
    local list, onScreen, bad = {}, 0, 0
    local screenH = ui.view.visible_area.h
    for _, h in ipairs(hits) do
        local item = h.text .. "=" .. h.cat
        if reflow then
            -- no refluxo, cada traço na tela tem de cair sob a mesma palavra na página refeita: confere o que o
            -- KOReader acha no meio da caixa (o mesmo que um toque ali). Traço cortado embaixo (pelo rodapé) não conta.
            local r = ui.view:pageToScreenTransform(page, h.rects[1])
            if r and r.y + r.h <= screenH then
                onScreen = onScreen + 1
                local pos = ui.view:screenToPageTransform({ x = r.x + r.w / 2, y = r.y + r.h / 2 })
                local found = pos and ui.document:getWordFromPosition(pos)
                if not (found and found.word == h.text) then
                    bad = bad + 1
                    item = item .. "(na tela: " .. tostring(found and found.word) .. ")"
                end
            end
        end
        list[#list + 1] = item
    end
    if reflow then
        table.sort(list)
        w(kind, tag .. ":", onScreen, "na tela,", bad, "erradas", (bad > 0 and table.concat(list, " ") or ""))
        Screen:shot(out .. "/" .. kind .. "-" .. tag .. ".png")
        return
    end
    table.sort(list)
    w(kind, tag .. ":", table.concat(list, " "))
    Screen:shot(out .. "/" .. kind .. "-" .. tag .. ".png")
end

function Driver:onReaderReady()
    local ui = self.ui
    if os.getenv("MARKSTEST_PREP") == "prep" then
        -- liga o refluxo pelo menu, como a pessoa faz, e fecha: o livro passa a abrir já com o refluxo (salvo no .sdr)
        UIManager:scheduleIn(3, function()
            ui:handleEvent(require("ui/event"):new("ToggleReflow"))
            UIManager:scheduleIn(5, function() log:close(); ui:onClose(); UIManager:quit() end)
        end)
        return
    end
    local day = 86400000
    local now = os.time() * 1000
    addWord(ui.bukvar, "книга", { state = "learning", due = now + 600000, step = 0, reps = 1, lapses = 0 })
    addWord(ui.bukvar, "замок", { state = "review", ivl = 5, due = now + 5 * day, reps = 3, lapses = 0, s = 5, d = 5 })
    addWord(ui.bukvar, "сказать", { state = "review", ivl = 40, due = now + 40 * day, reps = 6, lapses = 0, s = 40, d = 5 })
    ui.bukvar:refreshMarks()
    -- o refluxo refaz a página em segundo plano: espera mais antes de olhar
    local reflow = not ui.rolling and ui.document.configurable.text_wrap == 1
    UIManager:scheduleIn(reflow and 8 or 2, function()
        UIManager:forceRePaint()
        dump(ui, "inicio")
        local _, matcher = ui.bukvar.marksDeck()
        w("índice ix_fl:", tostring(matcher and matcher.qForms ~= nil))
        addWord(ui.bukvar, "москва")
        ui.bukvar:refreshMarks()
        UIManager:forceRePaint()
        dump(ui, "depois")
        if not ui.rolling then log:close(); UIManager:quit(); return end
        ui.dictionary:onLookupWord("книги")
        UIManager:scheduleIn(2.5, function()
            local win = DictQuickLookup.window_list[#DictQuickLookup.window_list]
            local def = win and win.results and win.results[1] and win.results[1].definition or ""
            w("popup:", def:match("★ (No seu baralho[^<]*)") or "(sem linha)")
            Screen:shot(out .. "/popup.png")
            if win then UIManager:close(win) end
            log:close()
            UIManager:quit()
        end)
    end)
end
return Driver
