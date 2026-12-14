--[[--
Fila de flashcards e respostas, portadas de `src/lib/queue.ts` (counts, nextCard, lastReview, withMemory) e do
`answer`/`undo` de `src/store.ts` do app. Funções puras sobre a tabela de dados do bukvar.json.

@module bukvar_queue
]]

local Srs = require("bukvar_srs")

local M = {}

local function live(d)
    local out = {}
    for _, w in pairs(d.words) do
        if not w.deleted then out[#out + 1] = w end
    end
    return out
end

local function liveReviews(d)
    local out = {}
    for _, r in pairs(d.reviews) do
        if not r.deleted then out[#out + 1] = r end
    end
    return out
end

local function isLearning(w) return w.srs.state == "learning" or w.srs.state == "relearning" end

--- {new, learn, review, doneToday, newTotal}, como counts() do app.
function M.counts(d, now)
    local today = Srs.dayStart(now)
    local newDone, done = 0, 0
    for _, r in ipairs(liveReviews(d)) do
        if r.ts >= today then
            done = done + 1
            if r.wasNew then newDone = newDone + 1 end
        end
    end
    local newLimit = (d.settings and d.settings.newLimit) or 20
    local newLeft = math.max(0, newLimit - newDone)
    local nNew, learn, review = 0, 0, 0
    for _, w in ipairs(live(d)) do
        local s = w.srs
        if s.state == "new" then nNew = nNew + 1
        elseif isLearning(w) and s.due <= now + Srs.LEARN_AHEAD then learn = learn + 1
        elseif s.state == "review" and s.due <= now then review = review + 1 end
    end
    return { new = math.min(nNew, newLeft), learn = learn, review = review, doneToday = done, newTotal = nNew }
end

-- desempate estável (o app usa a ordem de inserção; aqui, a criação e o id)
local function byDue(a, b)
    if a.srs.due ~= b.srs.due then return a.srs.due < b.srs.due end
    if (a.created or 0) ~= (b.created or 0) then return (a.created or 0) < (b.created or 0) end
    return a.id < b.id
end
local function byCreated(a, b)
    if (a.created or 0) ~= (b.created or 0) then return (a.created or 0) < (b.created or 0) end
    return a.id < b.id
end

local function first(list, pred, cmp)
    local best
    for _, w in ipairs(list) do
        if pred(w) and (not best or cmp(w, best)) then best = w end
    end
    return best
end

--[[--
Próximo cartão: aprendizado vencido, revisões vencidas, novas (até o limite do dia), aprendizado nos próximos
20 min. Devolve card (ou nil), counts e, sem cartão, nextDue (quando vence o próximo agendado).
]]
function M.nextCard(d, now)
    local c = M.counts(d, now)
    local words = live(d)
    local pick = first(words, function(w) return isLearning(w) and w.srs.due <= now end, byDue)
        or first(words, function(w) return w.srs.state == "review" and w.srs.due <= now end, byDue)
        or (c.new > 0 and first(words, function(w) return w.srs.state == "new" end, byCreated))
        or first(words, function(w) return isLearning(w) and w.srs.due <= now + Srs.LEARN_AHEAD end, byDue)
        or nil
    local nextDue
    if not pick then
        for _, w in ipairs(words) do
            if w.srs.state ~= "new" and (not nextDue or w.srs.due < nextDue) then nextDue = w.srs.due end
        end
    end
    return { card = pick, counts = c, nextDue = nextDue }
end

--- A última resposta (para desfazer).
function M.lastReview(d)
    local last
    for _, r in ipairs(liveReviews(d)) do
        if not last or r.ts > last.ts then last = r end
    end
    return last
end

--- O srs do cartão com a memória do FSRS preenchida (cartões de antes do FSRS: pelo histórico ou pelo SM-2).
function M.withMemory(d, w, now)
    local c = w.srs
    if c.state == "new" or (c.s ~= nil and c.d ~= nil) then return c end
    local hist = {}
    for _, r in ipairs(liveReviews(d)) do
        if r.wordId == w.id then hist[#hist + 1] = r end
    end
    table.sort(hist, function(a, b) return a.ts < b.ts end)
    local start
    for i, r in ipairs(hist) do
        if r.wasNew then start = i end
    end
    if not start then return Srs.fromSm2(c, now) end
    local since = {}
    for i = start, #hist do since[#since + 1] = hist[i] end
    local m = Srs.replay(since)
    if m.s == nil then return Srs.fromSm2(c, now) end
    local out = {}
    for k, v in pairs(c) do out[k] = v end
    out.s, out.d, out.last = m.s, m.d, m.last
    return out
end

--- Responde um cartão (grade 1–4), como answer() do app: agenda e guarda a resposta para desfazer.
function M.answer(d, wordId, grade, now, uid, rand)
    local w = d.words[wordId]
    if not w then return nil end
    local before = w.srs
    local retention = (d.settings and d.settings.retention) or Srs.DEFAULT_RETENTION
    w.srs = Srs.schedule(M.withMemory(d, w, now), grade, now, { retention = retention, rand = rand })
    w.updated = now
    local id = uid()
    d.reviews[id] = { id = id, wordId = wordId, ts = now, grade = grade, wasNew = before.state == "new",
        before = before, updated = now }
    d.updatedAt = now
    return id
end

--- Desfaz a última resposta, como undo() do app. Devolve false se não havia o que desfazer.
function M.undo(d, now)
    local last = M.lastReview(d)
    if not last then return false end
    local w = d.words[last.wordId]
    if w then
        w.srs = last.before
        w.updated = now
    end
    last.deleted, last.updated = true, now
    d.updatedAt = now
    return true
end

--- Prévia de cada botão ({[1] = "1 min", ...}) para o cartão, já com a memória preenchida.
function M.preview(d, w, now)
    local retention = (d.settings and d.settings.retention) or Srs.DEFAULT_RETENTION
    return Srs.preview(M.withMemory(d, w, now), now, retention)
end

return M
