--[[--
Uma sincronização com o Drive, como syncNow() do app (src/sync.ts): lê o bukvar.json do Drive, mescla registro
a registro com o do Kindle e grava de volta o que mudou, dos dois lados. Assim uma revisão no celular e uma
palavra salva no Kindle no mesmo dia não se apagam.

@module bukvar_sync
]]

local Merge = require("bukvar_merge")
local Store = require("bukvar_store")

local M = {}

local function countLive(t)
    local n = 0
    for _, r in pairs(t or {}) do
        if not r.deleted then n = n + 1 end
    end
    return n
end

--[[--
`drive`: um bukvar_gdrive.Drive; `localData`: os dados do Kindle; `codec`: {decode, encode, null, object}.
Devolve os dados mesclados e um resumo {localChanged, pushed, newWords, newReviews}, ou nil e o erro.
`localChanged` diz se é preciso gravar o bukvar.json do Kindle.
]]
function M.run(drive, localData, codec, now)
    local text, err = drive:pull()
    if text == nil then return nil, err end
    local remote
    if text then
        local ok, d = pcall(codec.decode, text)
        if not ok or type(d) ~= "table" then return nil, "o bukvar.json do Drive não é um JSON válido" end
        if d.app and d.app ~= "bukvar" then return nil, "o bukvar.json do Drive não é do Bukvar" end
        remote = Store.normalize(Store.stripNull(d, codec.null))
    end
    local merged = remote and Merge.merge(localData, remote, now) or localData
    local localChanged = not Merge.sameContent(merged, localData)
    local pushed = false
    if not remote or not Merge.sameContent(merged, remote) then
        local out, eerr = codec.encode(Store.asObjects(merged, codec.object))
        if not out then return nil, eerr end
        local ok, perr = drive:push(out)
        if not ok then return nil, perr end
        pushed = true
    end
    return merged, {
        localChanged = localChanged,
        pushed = pushed,
        newWords = countLive(merged.words) - countLive(localData.words),
        newReviews = countLive(merged.reviews) - countLive(localData.reviews),
    }
end

return M
