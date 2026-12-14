-- Aceita os diálogos do Bukvar, registra o que aparece e verifica o resultado da atualização.
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local out = os.getenv("BUKVAR_TEST_OUT")
local log = io.open(out .. "/updtest.txt", "w")
local function w(...) log:write(table.concat({...}, " "), "\n"); log:flush() end
local Driver = WidgetContainer:extend{ name = "updtest", is_doc_only = true }
function Driver:onReaderReady()
    local orig_show = UIManager.show
    UIManager.show = function(um, widget, ...)
        if widget and widget.text then w("DIÁLOGO:", (tostring(widget.text):gsub("\n", " "))) end
        if widget and widget.ok_callback then
            UIManager:nextTick(function() w("aceito"); widget.ok_callback() end)
            return
        end
        return orig_show(um, widget, ...)
    end
    UIManager.askForRestart = function(_, msg) w("REINICIAR:", msg) end
    UIManager:scheduleIn(2, function()
        local b = self.ui.bukvar
        w("versão em execução:", tostring(b.version), "dev?", tostring(b:isDevInstall()))
        b:checkForUpdate(true)
        UIManager:scheduleIn(3, function()
            local f = io.open(b.path .. "/_meta.lua"); local meta = f:read("*a"); f:close()
            w("versão no disco depois:", meta:match('version = "([^"]+)"') or "?")
            w("dicionário antes:", tostring(b.dictVersion()))
            b:checkDictionary(true)
            UIManager:scheduleIn(5, function()
                w("dicionário depois:", tostring(b.dictVersion()))
                local r = b:lookupResult("сказала")
                w("busca сказала:", r and r.definition:match('<div class="ipa">([^<]+)') or "nada")
                log:close()
                UIManager:quit()
            end)
        end)
    end)
end
return Driver
