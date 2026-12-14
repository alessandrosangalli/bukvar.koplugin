-- Entra com o código num Google falso (spec/fake_google.py), salva uma palavra, sincroniza, recebe uma palavra
-- "do celular" ao abrir a revisão, responde e confere que a resposta foi para o Drive. Com prints.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Screen = require("device").screen
local out = os.getenv("BUKVAR_TEST_OUT")
local base = os.getenv("BUKVAR_FAKE_GOOGLE")
local log = io.open(out .. "/drivetest.txt", "w")
local function w(...) log:write(table.concat({ ... }, " "), "\n"); log:flush() end
local Driver = WidgetContainer:extend{ name = "drivetest", is_doc_only = true }

function Driver:onReaderReady()
    local b = self.ui.bukvar
    local GDrive = require("bukvar_gdrive")
    GDrive.DEVICE_URL = base .. "/device/code"
    GDrive.TOKEN_URL = base .. "/token"
    GDrive.FILES = base .. "/drive/v3/files"
    GDrive.UPLOAD = base .. "/upload/drive/v3/files"
    local function state()
        local code, body = b.httpRequest{ method = "GET", url = base .. "/_state" }
        return code == 200 and require("rapidjson").decode(body) or {}
    end
    local function driveData()
        for _, f in pairs(state().files or {}) do
            if f.name == "bukvar.json" then return require("rapidjson").decode(f.content) end
        end
    end
    UIManager:scheduleIn(2, function()
        w("cliente:", b.googleClient() and b.googleClient().client_id or "nenhum")
        w("conectado antes:", tostring(b.driveSignedIn()))
        b:driveLogin()
        UIManager:scheduleIn(0.5, function() Screen:shot(out .. "/1-codigo.png") end)
        UIManager:scheduleIn(4, function()
            w("conectado depois:", tostring(b.driveSignedIn()))
            local d = driveData()
            w("primeira sincronização criou o arquivo:", tostring(d ~= nil))
            -- salva uma palavra no Kindle: sobe sozinha pouco depois (sem menu)
            local Store = require("bukvar_store")
            local dict = b.getDict()
            b.AFTER_SAVE = nil -- o padrão: logo depois de salvar
            b.updateData(function(dd)
                Store.saveWord(dd, Store.wordFromLookup(dd, "книги", dict:lookup("книги"), "Мы читали книги.", 1, nil),
                    os.time() * 1000, function() return "kindle1" end)
            end)
            w("pendente depois de salvar:", tostring(b.loadDriveState().dirty))
            UIManager:scheduleIn(4, function()
            d = driveData()
            w("palavra do Kindle no Drive:", d and d.words.kindle1 and d.words.kindle1.lemma or "não")
            w("pendente depois de sincronizar:", tostring(b.loadDriveState().dirty))
            -- outra palavra, e o Kindle vai dormir antes da sincronização agendada
            b.AFTER_SAVE = 1000
            b.updateData(function(dd)
                Store.saveWord(dd, Store.wordFromLookup(dd, "замке", dict:lookup("замке"), nil, 1, nil),
                    os.time() * 1000, function() return "kindle2" end)
            end)
            self.ui:handleEvent(require("ui/event"):new("Suspend"))
            d = driveData()
            w("ao dormir, enviou:", d and d.words.kindle2 and d.words.kindle2.lemma or "não")
            -- o celular salva uma palavra
            local now = os.time() * 1000
            b.httpRequest{ method = "POST", url = base .. "/_phone", headers = { ["Content-Type"] = "application/json" },
                body = require("rapidjson").encode({ id = "phone1", lemma = "дом", form = "дом", stressed = "дом",
                    meaning = "casa", sentence = require("rapidjson").null, created = now, updated = now,
                    srs = { state = "new", due = 0, ivl = 0, step = 0, reps = 0, lapses = 0 } }) }
            -- abrir a revisão traz a palavra do celular
            local scr = b:showReview()
            local local_ = b.loadData()
            w("palavra do celular no Kindle:", local_.words.phone1 and local_.words.phone1.lemma or "não")
            w("para agora:", tostring(b.dueCount()))
            UIManager:scheduleIn(1, function()
                scr:show(); scr:grade(3)
                UIManager:scheduleIn(1, function()
                    scr:onClose() -- fecha: as respostas vão para o Drive
                    UIManager:scheduleIn(2, function()
                        local dd = driveData()
                        local n = 0
                        for _, r in pairs(dd.reviews or {}) do if not r.deleted then n = n + 1 end end
                        w("respostas no Drive:", tostring(n))
                        local calls = state().calls or {}
                        w("chamadas:", tostring(#calls))
                        log:close()
                        UIManager:quit()
                    end)
                end)
            end)
            end)
        end)
    end)
end
return Driver
