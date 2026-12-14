--[[--
Mescla duas versões do `bukvar.json` registro a registro, portada de `src/lib/merge.ts`.

Vence o registro com `updated` maior; empate fica com `a` (o deste aparelho). Lápides
(`deleted = true`) mais velhas que 120 dias são descartadas. Funções puras.

@module bukvar_merge
]]

local M = {}

--- Lápides mais velhas que isso já chegaram a todos os aparelhos.
M.TOMBSTONE_TTL = 120 * 86400000
M.TABLES = { "books", "words", "mine", "reviews" }

local function mergeRecords(a, b, now)
    local out = {}
    a, b = a or {}, b or {}
    local function take(k)
        if out[k] ~= nil then return end
        local x, y = a[k], b[k]
        local win
        if not x then win = y
        elseif not y then win = x
        elseif (y.updated or 0) > (x.updated or 0) then win = y
        else win = x end
        if win.deleted and now - (win.updated or 0) > M.TOMBSTONE_TTL then
            out[k] = false -- marca como visto; limpo abaixo
        else
            out[k] = win
        end
    end
    for k in pairs(a) do take(k) end
    for k in pairs(b) do take(k) end
    for k, v in pairs(out) do
        if v == false then out[k] = nil end
    end
    return out
end

local function same(a, b)
    a, b = a or {}, b or {}
    for k, x in pairs(a) do
        local y = b[k]
        if not y or y.updated ~= x.updated or (not not y.deleted) ~= (not not x.deleted) then return false end
    end
    for k in pairs(b) do
        if not a[k] then return false end
    end
    return true
end

local DEFAULT_SETTINGS = { newLimit = 20, retention = 0.9, updated = 0 }

--- Dados vazios, como `emptyData()` do app.
function M.emptyData()
    return {
        v = 1, app = "bukvar", updatedAt = 0,
        books = {}, words = {}, mine = {}, reviews = {},
        settings = { newLimit = 20, retention = 0.9, updated = 0 },
    }
end

function M.merge(a, b, now)
    now = now or os.time() * 1000
    local sa, sb = a.settings or DEFAULT_SETTINGS, b.settings or DEFAULT_SETTINGS
    local out = {
        v = math.max(a.v or 1, b.v or 1),
        app = "bukvar",
        updatedAt = math.max(a.updatedAt or 0, b.updatedAt or 0),
        settings = (sb.updated or 0) > (sa.updated or 0) and sb or sa,
    }
    for _, t in ipairs(M.TABLES) do out[t] = mergeRecords(a[t], b[t], now) end
    return out
end

--- Mesmo conteúdo (ignora updatedAt).
function M.sameContent(a, b)
    for _, t in ipairs(M.TABLES) do
        if not same(a[t], b[t]) then return false end
    end
    return ((a.settings or DEFAULT_SETTINGS).updated or 0) == ((b.settings or DEFAULT_SETTINGS).updated or 0)
end

return M
