-- Testes do port do agendador (bukvar_srs.lua) contra o TypeScript.
--
--   cd koreader/bukvar.koplugin && TZ=America/Sao_Paulo luajit spec/run.lua
--
-- Ou spec/run.sh, que roda nos dois fusos dos casos de referência (e usa o LuaJIT do pacote
-- Python `lupa` se não houver luajit instalado).
--
-- Casos:
--   spec/fsrs_ref.json                   memória do FSRS (cópia de src/lib/__fixtures__ do app, do py-fsrs)
--   spec/ref_<fuso>.json                 agendador completo, gerado de srs.ts por tools/gen_koreader_ref.mjs no app
package.path = "./?.lua;./spec/?.lua;" .. package.path
local json = require("json")
local srs = require("bukvar_srs")

local tz = os.getenv("TZ")
local failures, checks = 0, 0
local function fail(where, msg)
    failures = failures + 1
    if failures <= 20 then print(("FALHA %s: %s"):format(where, msg)) end
end
local function eq(where, got, exp)
    checks = checks + 1
    if got ~= exp then fail(where, ("esperava %s, veio %s"):format(tostring(exp), tostring(got))) end
end
local function close(where, got, exp, tol)
    checks = checks + 1
    if got == nil or exp == nil then
        if got ~= exp then fail(where, ("esperava %s, veio %s"):format(tostring(exp), tostring(got))) end
        return
    end
    tol = tol or 1e-9
    if math.abs(got - exp) > tol * math.max(1, math.abs(exp)) then
        fail(where, ("esperava %.17g, veio %.17g"):format(exp, got))
    end
end

-- -------------------------------------------------- memória (py-fsrs)
local cases = json.read("spec/fsrs_ref.json")
for ci, c in ipairs(cases) do
    local m = nil
    for i, ge in ipairs(c.seq) do
        local exp = c.out[i]
        local where = ("fsrs_ref #%d passo %d"):format(ci, i)
        m = srs.nextMemory(m, ge[2], ge[1])
        close(where .. " s", m.s, exp.s)
        close(where .. " d", m.d, exp.d)
        eq(where .. " ivl", srs.nextInterval(m.s), exp.ivl)
        eq(where .. " ivl95", srs.nextInterval(m.s, 0.95), exp.ivl95)
    end
end
print(("fsrs_ref.json: %d casos"):format(#cases))

-- -------------------------------------------------- sanidade (como em srs.test.ts)
close("retrievability(10, 10)", srs.retrievability(10, 10), 0.9, 1e-10)
eq("nextInterval(10)", srs.nextInterval(10), 10)
do
    local p = srs.preview(srs.newSrs(), 0)
    eq("preview 1", p[1], "1 min")
    eq("preview 2", p[2], "6 min")
    eq("preview 3", p[3], "10 min")
    eq("preview 4", p[4], srs.nextInterval(8.2956) .. " d")
    eq("fmtWait 45 d", srs.fmtWait(45 * 86400000), "1,5 m")
    eq("fmtWait 365 d", srs.fmtWait(365 * 86400000), "1 a")
    eq("fuzzed(2)", srs.fuzzed(2, math.random), 2)
    local card = srs.newSrs()
    local before = srs.schedule(card, 3, 1000, { fuzz = false })
    eq("schedule não muda o original", card.state, "new")
    eq("schedule passo 1", before.step, 1)
end

-- -------------------------------------------------- agendador (srs.ts)
if not tz then
    print("TZ não definido: pulando os casos do agendador (rode com TZ=America/Sao_Paulo ou spec/run.sh)")
else
    local path = "spec/ref_" .. tz:gsub("/", "_") .. ".json"
    local f = io.open(path, "rb")
    if not f then
        print(("sem casos para o fuso %s (%s): gere com tools/gen_koreader_ref.mjs no repositório do app"):format(tz, path))
        failures = failures + 1
    else
        f:close()
        local ref = json.read(path)
        eq("fuso dos casos", ref.tz, tz)

        for i, d in ipairs(ref.dates) do
            eq(("data #%d dayStart(%d)"):format(i, d.a), srs.dayStart(d.a), d.dayStart)
            eq(("data #%d daysBetween"):format(i), srs.daysBetween(d.a, d.b), d.days)
        end
        for i, r in ipairs(ref.replays) do
            local m = srs.replay(r.answers)
            close(("replay #%d s"):format(i), m.s, r.out.s)
            close(("replay #%d d"):format(i), m.d, r.out.d)
            eq(("replay #%d last"):format(i), m.last, r.out.last)
        end
        for _, w in ipairs(ref.waits) do
            eq(("fmtWait(%d)"):format(w.ms), srs.fmtWait(w.ms), w.out)
        end

        local nsteps = 0
        for si, seq in ipairs(ref.sequences) do
            local card = seq.card
            for i, st in ipairs(seq.steps) do
                nsteps = nsteps + 1
                local where = ("sequência #%d passo %d"):format(si, i)
                local p = srs.preview(card, st.now, seq.retention)
                for g = 1, 4 do eq(where .. " preview " .. g, p[g], st.preview[tostring(g)]) end
                close(where .. " recallChance", srs.recallChance(card, st.now), st.recall)
                local r = st.r
                local out = srs.schedule(card, st.grade, st.now,
                    { retention = seq.retention, fuzz = st.fuzz, rand = function() return r end })
                local exp = st.out
                for _, k in ipairs({ "state", "due", "ivl", "step", "reps", "lapses", "last", "ease" }) do
                    eq(where .. " " .. k, out[k], exp[k])
                end
                close(where .. " s", out.s, exp.s)
                close(where .. " d", out.d, exp.d)
                -- segue com o cartão do TS, para um erro não se espalhar pelo resto da sequência
                card = exp
            end
        end
        print(("%s: %d sequências (%d respostas), %d datas, %d replays, %d esperas"):format(
            path, #ref.sequences, nsteps, #ref.dates, #ref.replays, #ref.waits))
    end
end

-- -------------------------------------------------- mescla (como em merge.test.ts)
do
    local mg = require("bukvar_merge")
    local function word(id, updated, extra)
        local w = { id = id, lemma = id, form = id, created = 0, srs = srs.newSrs(), updated = updated }
        for k, v in pairs(extra or {}) do w[k] = v end
        return w
    end
    local function data(words, updatedAt)
        local d = mg.emptyData()
        d.updatedAt = updatedAt or 1
        for _, w in ipairs(words) do d.words[w.id] = w end
        return d
    end
    local m = mg.merge(data({ word("a", 1) }), data({ word("b", 2) }))
    eq("mescla junta a", m.words.a ~= nil, true)
    eq("mescla junta b", m.words.b ~= nil, true)

    m = mg.merge(data({ word("a", 5, { meaning = "novo" }), word("b", 1) }),
        data({ word("a", 3, { meaning = "velho" }), word("b", 9, { meaning = "pc" }) }))
    eq("mais recente vence (a)", m.words.a.meaning, "novo")
    eq("mais recente vence (b)", m.words.b.meaning, "pc")
    eq("empate fica com o local", mg.merge(data({ word("c", 4, { meaning = "aqui" }) }),
        data({ word("c", 4, { meaning = "lá" }) })).words.c.meaning, "aqui")

    local now = 10 * mg.TOMBSTONE_TTL
    m = mg.merge(data({ word("a", now - 1, { deleted = true }) }), data({ word("a", now - 5) }), now)
    eq("exclusão vence edição antiga", m.words.a.deleted, true)
    local later = mg.merge(m, mg.emptyData(), now + mg.TOMBSTONE_TTL + 1)
    eq("lápide velha some", later.words.a, nil)

    local a = data({ word("a", 1) }, 5)
    eq("nada novo", mg.sameContent(mg.merge(a, data({ word("a", 1) }, 9)), a), true)
    eq("algo novo", mg.sameContent(mg.merge(a, data({ word("b", 1) })), a), false)
    print("bukvar_merge: casos do merge.test.ts")
end

print(("%d verificações, %d falhas"):format(checks, failures))
if failures > 0 then os.exit(1) end
