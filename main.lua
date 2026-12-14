--[[--
Bukvar para o KOReader (esqueleto).

Por enquanto só registra o menu e mostra onde o plugin procura o dicionário e os dados.
O plano está no README e em docs/KOREADER.md do app (github.com/alessandrosangalli/bukvar). Prontos e testados fora do KOReader:
`bukvar_srs.lua` (FSRS-6) e `bukvar_merge.lua` (mescla do bukvar.json); veja spec/run.sh.

AINDA NÃO TESTADO NUM KOREADER DE VERDADE.

@module koplugin.bukvar
]]

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local Bukvar = WidgetContainer:extend{
    name = "bukvar",
    is_doc_only = false,
}

--- Pasta com bukvar-dict.sqlite e bukvar.json (koreader/bukvar/ no Kindle: /mnt/us/koreader/bukvar/).
function Bukvar:dataDir()
    return DataStorage:getDataDir() .. "/bukvar"
end

function Bukvar:init()
    self.ui.menu:registerToMainMenu(self)
end

local function exists(path)
    return lfs.attributes(path, "mode") == "file"
end

function Bukvar:addToMainMenu(menu_items)
    menu_items.bukvar = {
        text = _("Bukvar"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = _("Sobre"),
                keep_menu_open = true,
                callback = function()
                    local dir = self:dataDir()
                    local dict = dir .. "/bukvar-dict.sqlite"
                    local data = dir .. "/bukvar.json"
                    UIManager:show(InfoMessage:new{
                        text = T(_("Bukvar (esqueleto)\n\nDicionário: %1\n%2\n\nDados: %3\n%4"),
                            dict, exists(dict) and _("encontrado") or _("não encontrado"),
                            data, exists(data) and _("encontrado") or _("não encontrado")),
                    })
                end,
            },
        },
    }
end

return Bukvar
