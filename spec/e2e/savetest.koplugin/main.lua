-- Toque longo de verdade numa palavra do texto, aperta "★ Salvar no Bukvar" e confere o bukvar.json.
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Screen = require("device").screen
local time = require("ui/time")
local out = os.getenv("BUKVAR_TEST_OUT")
local log = io.open(out .. "/savetest.txt", "w")
local function w(...) log:write(table.concat({ ... }, " "), "\n"); log:flush() end
local Driver = WidgetContainer:extend{ name = "savetest", is_doc_only = true }

-- acha na tela a caixa de uma palavra do texto
local function wordBox(ui, word)
    local res = ui.document:findText(word, 0, false, true, -1, false, 1)
    if not res or not res[1] then return nil end
    local boxes = ui.document:getScreenBoxesFromPositions(res[1].start, res[1]["end"], true)
    return boxes and boxes[1]
end

local function hold(ui, word, after)
    local box = wordBox(ui, word)
    if not box then w("palavra não achada na tela:", word); return after() end
    local pos = Geom:new{ x = box.x + box.w / 2, y = box.y + box.h / 2, w = 0, h = 0 }
    ui.highlight:onHold(nil, { ges = "hold", pos = pos, time = time.now() })
    ui.highlight:onHoldRelease(nil, { ges = "hold_release", pos = pos, time = time.now() })
    UIManager:scheduleIn(2.5, after)
end

local function pressSave(tag)
    local popup = DictQuickLookup.window_list[#DictQuickLookup.window_list]
    if not popup then w(tag, "sem popup"); return end
    local b = popup.button_table and popup.button_table.button_by_id and popup.button_table.button_by_id.bukvar_save
    w(tag, "popup:", tostring(popup.dictionary), "botão:", b and b.text or "não há")
    if b then
        b.callback()
        w(tag, "botão depois:", b.text)
    end
    Screen:shot(out .. "/" .. tag .. ".png")
    UIManager:close(popup)
end

function Driver:onReaderReady()
    local ui = self.ui
    UIManager:scheduleIn(2, function()
        hold(ui, "книги", function()
            pressSave("1-книги")
            hold(ui, "книги", function()
                pressSave("2-книги-de-novo")
                hold(ui, "сказала", function()
                    pressSave("3-сказала")
                    -- seleciona uma frase e aperta "★ Frase no Bukvar" no menu da seleção
                    local sent = "Мы стали читать книги о старом замке."
                    local res = ui.document:findText(sent, 0, false, true, -1, false, 1)
                    if res and res[1] then
                        ui.highlight.selected_text = { text = sent, pos0 = res[1].start, pos1 = res[1]["end"],
                            sboxes = ui.document:getScreenBoxesFromPositions(res[1].start, res[1]["end"], true) }
                        ui.highlight:onShowHighlightMenu()
                        UIManager:forceRePaint()
                        Screen:shot(out .. "/5-menu-selecao.png")
                        local found
                        for _, row in ipairs(ui.highlight.highlight_dialog.buttons or {}) do
                            for _, btn in ipairs(row) do
                                if btn.text == "★ Frase no Bukvar" then found = btn end
                            end
                        end
                        w("botão de frase:", found and found.text or "não há")
                        if found then found.callback() end
                        -- de novo: não duplica
                        ui.bukvar:saveSentence(sent)
                    else
                        w("frase não achada na tela")
                    end
                    local f = io.open(ui.bukvar.dataDir() .. "/bukvar.json", "rb")
                    local raw = f and f:read("*a") or ""
                    if f then f:close() end
                    w("arquivo:", raw)
                    local d = ui.bukvar.loadData()
                    for _, x in ipairs(require("bukvar_store").liveWords(d)) do
                        if x.kind == "sentence" then
                            w("frase:", x.lemma, "| tradução", tostring(x.sentencePt), "| página", tostring(x.page))
                        end
                        if x.kind ~= "sentence" then w("palavra:", x.lemma, "|", tostring(x.stressed), "|", tostring(x.meaning), "|",
                            tostring(x.sentence), "| página", tostring(x.page)) end
                    end
                    w("contagem no menu:", tostring(ui.bukvar.countWords()))
                    ui.bukvar:showSavedWords()
                    UIManager:scheduleIn(1.5, function()
                        Screen:shot(out .. "/4-palavras-salvas.png")
                        log:close()
                        UIManager:quit()
                    end)
                end)
            end)
        end)
    end)
end
return Driver
