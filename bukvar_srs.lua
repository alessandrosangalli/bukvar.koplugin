--[[--
Agendador FSRS-6 do Bukvar, portado de `src/lib/srs.ts` (mesmos nomes, mesmas fórmulas).

Funções puras, sem dependências do KOReader: roda em qualquer Lua 5.1/LuaJIT. Tempos em
milissegundos desde 1970, como no `bukvar.json`. Um cartão (`srs`) é uma tabela com
`state` ("new", "learning", "relearning", "review"), `due`, `ivl`, `step`, `reps`, `lapses`,
`s`, `d`, `last` e, só em cartões de antes do FSRS, `ease`. `nil` faz o papel do `null` do JSON.

Os testes (`spec/run.lua`) comparam este port com o TypeScript.

@module bukvar_srs
]]

local M = {}

M.MIN = 60000
M.DAY = 86400000
M.LEARN_STEPS = { 1 * M.MIN, 10 * M.MIN }
M.RELEARN_STEPS = { 10 * M.MIN }
--- Mostra cartões em aprendizado que vencem nos próximos 20 min.
M.LEARN_AHEAD = 20 * M.MIN
--- O dia de estudo vira às 4h.
M.DAY_START_HOUR = 4
M.MAX_IVL = 36500
M.DEFAULT_RETENTION = 0.9

--- Parâmetros padrão do FSRS-6 (py-fsrs DEFAULT_PARAMETERS), em base 0 como no TS: w(0) .. w(20).
M.W = {
    0.212, 1.2931, 2.3065, 8.2956, 6.4133, 0.8334, 3.0194, 0.001, 1.8722, 0.1666, 0.796, 1.4835, 0.0614, 0.2629, 1.6483,
    0.6014, 1.8729, 0.5425, 0.0912, 0.0658, 0.1542,
}
local W = M.W
local function w(i) return W[i + 1] end

local exp, floor, min, max = math.exp, math.floor, math.min, math.max
local DECAY = -w(20)
local FACTOR = 0.9 ^ (1 / DECAY) - 1
local S_MIN = 0.001

--- Math.round do JavaScript (meio arredonda para cima).
local function round(x) return floor(x + 0.5) end
M.round = round

local function copy(t)
    local o = {}
    for k, v in pairs(t) do o[k] = v end
    return o
end

function M.newSrs()
    return { state = "new", due = 0, ivl = 0, step = 0, reps = 0, lapses = 0 }
end

-- ------------------------------------------------------------------ datas
-- os.date/os.time trabalham em segundos e na hora local, como o Date do JS.

local function localTime(y, m, d, h)
    return os.time({ year = y, month = m, day = d, hour = h, min = 0, sec = 0 }) * 1000
end

--- Início do dia de estudo (4h, hora local) que contém `ts`.
function M.dayStart(ts)
    local t = os.date("*t", floor((ts - M.DAY_START_HOUR * 3600000) / 1000))
    return localTime(t.year, t.month, t.day, M.DAY_START_HOUR)
end

--- Dias de estudo entre duas datas (0 = mesmo dia).
function M.daysBetween(from, to)
    return max(0, round((M.dayStart(to) - M.dayStart(from)) / M.DAY))
end

--- 4h de daqui a N dias, respeitando horário de verão (os.time normaliza o dia).
local function dueInDays(days, now)
    local t = os.date("*t", floor(M.dayStart(now) / 1000))
    return localTime(t.year, t.month, t.day + round(days), M.DAY_START_HOUR)
end

-- ---------------------------------------------------------------- memória
local function clampD(d) return min(10, max(1, d)) end
local function clampS(s) return max(S_MIN, s) end

--- Chance de lembrar depois de `t` dias com estabilidade `s`.
function M.retrievability(t, s)
    return (1 + (FACTOR * t) / s) ^ DECAY
end

--- Dias até a chance de lembrar cair a `r`.
function M.nextInterval(s, r)
    r = r or M.DEFAULT_RETENTION
    return min(M.MAX_IVL, max(1, round((s / FACTOR) * (r ^ (1 / DECAY) - 1))))
end

local function initS(g) return clampS(w(g - 1)) end
local function initD(g, clamp)
    local d = w(4) - exp(w(5) * (g - 1)) + 1
    if clamp == false then return d end
    return clampD(d)
end
local function nextD(d, g)
    local delta = -w(6) * (g - 3)
    local damped = d + ((10 - d) * delta) / 9
    return clampD(w(7) * initD(4, false) + (1 - w(7)) * damped)
end
local function recallS(d, s, r, g)
    return s * (1 + exp(w(8)) * (11 - d) * s ^ -w(9) * (exp((1 - r) * w(10)) - 1)
        * (g == 2 and w(15) or 1) * (g == 4 and w(16) or 1))
end
local function forgetS(d, s, r)
    return min(w(11) * d ^ -w(12) * ((s + 1) ^ w(13) - 1) * exp((1 - r) * w(14)), s / exp(w(17) * w(18)))
end
local function shortTermS(s, g)
    local inc = exp(w(17) * (g - 3 + w(18))) * s ^ -w(19)
    if g >= 2 then inc = max(inc, 1) end
    return clampS(s * inc)
end

--- Nova memória `{s, d}` depois de responder `g`, `elapsed` dias após a última resposta (`m` nil: cartão novo).
function M.nextMemory(m, elapsed, g)
    if not m then return { s = initS(g), d = initD(g) } end
    if elapsed < 1 then return { s = shortTermS(m.s, g), d = nextD(m.d, g) } end
    local r = M.retrievability(elapsed, m.s)
    local s = g == 1 and forgetS(m.d, m.s, r) or recallS(m.d, m.s, r, g)
    return { s = clampS(s), d = nextD(m.d, g) }
end

--- Refaz a memória a partir das respostas `{ts, grade}` (em ordem), desde que o cartão era novo.
function M.replay(answers)
    local m, last = nil, nil
    for _, a in ipairs(answers) do
        m = M.nextMemory(m, last == nil and 0 or M.daysBetween(last, a.ts), a.grade)
        last = a.ts
    end
    return { s = m and m.s, d = m and m.d, last = last }
end

--- Estimativa para um cartão do SM-2 sem histórico: estabilidade ≈ intervalo, dificuldade pela facilidade.
function M.fromSm2(c, now)
    if c.state == "new" or c.s ~= nil then return c end
    local ease = c.ease or 2.5
    local review = c.state == "review" or c.ivl > 0
    local o = copy(c)
    o.s = review and max(c.ivl, 1) or initS(3)
    o.d = clampD(5 + ((2.5 - ease) * 5) / 1.2)
    o.last = review and min(now, c.due - max(c.ivl, 1) * M.DAY) or min(now, c.due)
    return o
end

-- ------------------------------------------------------------ agendamento
local FUZZ_RANGES = { { 2.5, 7, 0.15 }, { 7, 20, 0.1 }, { 20, math.huge, 0.05 } }

function M.fuzzed(days, rand)
    if days < 2.5 then return days end
    local delta = 1
    for _, r in ipairs(FUZZ_RANGES) do
        delta = delta + r[3] * max(min(days, r[2]) - r[1], 0)
    end
    local lo = round(days - delta)
    local hi = min(round(days + delta), M.MAX_IVL)
    lo = min(max(2, lo), hi)
    return min(floor(rand() * (hi - lo + 1) + lo), M.MAX_IVL)
end

--[[--
Responde um cartão e devolve o novo `srs` (o original não muda).
`opt`: `retention` (padrão 0,9), `rand` (padrão math.random), `fuzz` (padrão true).
Cartões antigos do SM-2 passam antes por `replay` ou `fromSm2` (aqui, `fromSm2` se não tiverem `s`).
]]
function M.schedule(card, grade, now, opt)
    opt = opt or {}
    local retention = opt.retention or M.DEFAULT_RETENTION
    local rand = opt.rand or math.random
    local fuzz = opt.fuzz ~= false

    local src = M.fromSm2(card, now)
    local c = copy(src)
    c.reps = src.reps + 1
    c.last = now
    c.ease = nil
    local st = src.state
    local prev = nil
    if src.s ~= nil and src.d ~= nil and st ~= "new" then prev = { s = src.s, d = src.d } end
    local elapsed = src.last ~= nil and M.daysBetween(src.last, now) or 0
    local m = M.nextMemory(prev, elapsed, grade)
    c.s, c.d = m.s, m.d

    local function toReview(days)
        if fuzz then days = M.fuzzed(days, rand) end
        c.state, c.ivl, c.step, c.due = "review", days, 0, dueInDays(days, now)
    end

    if st == "review" then
        if grade == 1 then
            c.state, c.step, c.lapses, c.due = "relearning", 0, c.lapses + 1, now + M.RELEARN_STEPS[1]
            return c
        end
        -- Difícil < Bom < Fácil, como no Anki: as três respostas sempre dão intervalos diferentes
        local hard = M.nextInterval(M.nextMemory(prev, elapsed, 2).s, retention)
        local good = M.nextInterval(M.nextMemory(prev, elapsed, 3).s, retention)
        local easy = M.nextInterval(M.nextMemory(prev, elapsed, 4).s, retention)
        hard = min(hard, good)
        good = max(good, hard + 1)
        easy = max(easy, good + 1)
        toReview(min(M.MAX_IVL, grade == 2 and hard or grade == 3 and good or easy))
        return c
    end

    local steps = st == "relearning" and M.RELEARN_STEPS or M.LEARN_STEPS
    if st == "new" then c.state = "learning" end
    local step = st == "new" and 0 or c.step
    -- steps[step + 1] aqui é steps[step] no TS (base 0)
    if step >= #steps and grade > 1 then
        toReview(M.nextInterval(m.s, retention))
    elseif grade == 1 then
        c.step, c.due = 0, now + steps[1]
    elseif grade == 2 then
        local wait
        if step == 0 then
            wait = #steps > 1 and (steps[1] + steps[2]) / 2 or steps[1] * 1.5
        else
            wait = steps[step + 1]
        end
        c.step, c.due = step, now + wait
    elseif grade == 3 and step + 1 < #steps then
        c.step, c.due = step + 1, now + steps[step + 2]
    else
        toReview(M.nextInterval(m.s, retention))
    end
    return c
end

-- -------------------------------------------------------------- exibição
--- x.toFixed(1) do JS sem o ",0" final e com vírgula.
local function oneDecimal(x, unit)
    local s = string.format("%.1f", x):gsub("%.0$", ""):gsub("%.", ",")
    return s .. " " .. unit
end

function M.fmtWait(ms)
    local s = ms / 1000
    if s < 3600 then return max(1, round(s / 60)) .. " min" end
    if s < 86400 * 0.9 then return round(s / 3600) .. " h" end
    local d = s / 86400
    if d < 30 then return round(d) .. " d" end
    if d < 365 then return oneDecimal(d / 30, "m") end
    return oneDecimal(d / 365, "a")
end

--- Quanto tempo cada botão daria: {[1] = "1 min", [2] = "6 min", ...}.
function M.preview(c, now, retention)
    local out = {}
    for g = 1, 4 do
        local n = M.schedule(c, g, now, { retention = retention or M.DEFAULT_RETENTION, fuzz = false })
        out[g] = M.fmtWait(n.state == "review" and n.ivl * M.DAY or n.due - now)
    end
    return out
end

--- Chance de lembrar agora (0–1), ou nil para cartões novos.
function M.recallChance(c, now)
    if c.state == "new" or c.s == nil or c.last == nil then return nil end
    return M.retrievability(M.daysBetween(c.last, now), c.s)
end

return M
