-- Salva três palavras, abre a revisão, mostra a resposta, responde, desfaz e esvazia a fila, com prints.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Screen = require("device").screen
local out = os.getenv("BUKVAR_TEST_OUT")
local log = io.open(out .. "/reviewtest.txt", "w")
local function w(...) log:write(table.concat({ ... }, " "), "\n"); log:flush() end
local Driver = WidgetContainer:extend{ name = "reviewtest", is_doc_only = true }

function Driver:onReaderReady()
    local b = self.ui.bukvar
    UIManager:scheduleIn(2, function()
        local Store = require("bukvar_store")
        local dict = b.getDict()
        b.updateData(function(d)
            for i, word in ipairs({ "книги", "сказала", "замке" }) do
                local r = dict:lookup(word)
                Store.saveWord(d, Store.wordFromLookup(d, word, r,
                    i == 1 and "Мы стали читать книги о старом замке." or nil, 1, nil), 1000 * i)
            end
        end)
        w("para agora:", tostring(b.dueCount()))
        local scr = b:showReview()
        local steps = {
            function() w("frente:", scr.card and scr.card.lemma or "nada"); Screen:shot(out .. "/1-frente.png"); scr:show() end,
            function() Screen:shot(out .. "/2-verso.png"); w("verso de", scr.card.lemma, "ipa", scr.ipa or "nenhuma"); scr:grade(3) end,
            function() w("depois de Bom, próximo:", scr.card and scr.card.lemma or "nada"); scr:undo() end,
            function() w("depois de desfazer:", scr.card and scr.card.lemma or "nada", "estado", scr.card and scr.card.srs.state or "?") end,
        }
        -- depois, responde tudo com Fácil até a fila esvaziar
        local i = 0
        local function nextStep()
            i = i + 1
            if steps[i] then
                steps[i]()
                UIManager:scheduleIn(1, nextStep)
            elseif scr.card then
                scr:show(); scr:grade(4)
                UIManager:scheduleIn(0.5, nextStep)
            else
                Screen:shot(out .. "/3-vazio.png")
                local d = b.loadData()
                local nrev = 0
                for _, r in pairs(d.reviews) do if not r.deleted then nrev = nrev + 1 end end
                local states = {}
                for _, x in ipairs(Store.liveWords(d)) do states[#states + 1] = x.lemma .. "=" .. x.srs.state end
                table.sort(states)
                w("respostas gravadas:", tostring(nrev))
                w("estados:", table.concat(states, " "))
                w("para agora no fim:", tostring(b.dueCount()))
                scr:onClose()
                log:close()
                UIManager:quit()
            end
        end
        UIManager:scheduleIn(1.5, nextStep)
    end)
end
return Driver
