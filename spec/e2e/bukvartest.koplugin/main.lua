-- Dirige o teste: busca palavras pelo caminho normal do dicionário, registra os resultados e tira prints.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local Screen = require("device").screen
local out_dir = os.getenv("BUKVAR_TEST_OUT")
local Driver = WidgetContainer:extend{ name = "bukvartest", is_doc_only = true }
local words = { "книги", "стали", "замке", "ещё", "Москвы", "сказала", "hello" }
local log = io.open(out_dir .. "/results.txt", "w")
function Driver:step(i)
    if i > #words then log:close(); UIManager:quit(); return end
    local w = words[i]
    self.ui.dictionary:onLookupWord(w)
    UIManager:scheduleIn(2.5, function()
        local win = DictQuickLookup.window_list[#DictQuickLookup.window_list]
        log:write("== " .. w .. "\n")
        if win then
            for j, r in ipairs(win.results) do
                log:write(("  [%d] dict=%s word=%s is_html=%s def=%s\n"):format(j, tostring(r.dict), tostring(r.word),
                    tostring(r.is_html), (tostring(r.definition):gsub("\n", " ")):sub(1, 160)))
            end
            log:write("  popup: dict=" .. tostring(win.dictionary) .. " is_html=" .. tostring(win.is_html) .. "\n")
            Screen:shot(out_dir .. "/" .. i .. "-" .. w .. ".png")
            UIManager:close(win)
        else
            log:write("  (sem popup)\n")
        end
        log:flush()
        UIManager:scheduleIn(1, function() self:step(i + 1) end)
    end)
end
function Driver:onReaderReady()
    UIManager:scheduleIn(2, function() self:step(1) end)
end
return Driver
