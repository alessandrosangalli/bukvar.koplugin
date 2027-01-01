-- Testes contra o app: agendador (bukvar_srs.lua), mescla (bukvar_merge.lua) e busca no dicionário (bukvar_dict.lua).
--
--   TZ=America/Sao_Paulo luajit spec/run.lua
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
local Store = require("bukvar_store")
local Srs = srs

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

-- -------------------------------------------------- fila de flashcards (queue.ts e answer/undo do app)
do
    local Q = require("bukvar_queue")
    if tz == "America/Sao_Paulo" then
        local ref = json.read("spec/queue_ref.json")
        local nsnap, nans = 0, 0
        for di, deck in ipairs(ref.decks) do
            local d = deck.data
            for _, t in ipairs({ "books", "words", "mine", "reviews" }) do d[t] = d[t] or {} end
            for si, sn in ipairs(deck.snaps) do
                nsnap = nsnap + 1
                local where = ("fila #%d momento %d"):format(di, si)
                local r = Q.nextCard(d, sn.now)
                for _, k in ipairs({ "new", "learn", "review", "doneToday", "newTotal" }) do
                    eq(where .. " counts." .. k, r.counts[k], sn.counts[k])
                end
                eq(where .. " próximo cartão", r.card and r.card.id, sn.card)
                eq(where .. " nextDue", r.nextDue, sn.nextDue)
                for id, exp in pairs(sn.cards) do
                    local m = Q.withMemory(d, d.words[id], sn.now)
                    close(where .. " " .. id .. " s", m.s, exp.s)
                    close(where .. " " .. id .. " d", m.d, exp.d)
                    eq(where .. " " .. id .. " last", m.last, exp.last)
                    local p = Q.preview(d, d.words[id], sn.now)
                    for g = 1, 4 do eq(where .. " " .. id .. " prévia " .. g, p[g], exp.preview[tostring(g)]) end
                end
            end
            for ai, a in ipairs(deck.answers) do
                nans = nans + 1
                local where = ("fila #%d resposta %d"):format(di, ai)
                eq(where .. " cartão", Q.nextCard(d, a.now).card.id, a.card)
                local rv = a.r
                Q.answer(d, a.card, a.grade, a.now, function() return ("a%d_%d"):format(di - 1, ai - 1) end,
                    function() return rv end)
                local got, exp = d.words[a.card].srs, a.srs
                for _, k in ipairs({ "state", "due", "ivl", "step", "reps", "lapses", "last", "ease" }) do
                    eq(where .. " " .. k, got[k], exp[k])
                end
                close(where .. " s", got.s, exp.s)
                close(where .. " d", got.d, exp.d)
            end
        end
        print(("queue_ref.json: %d momentos, %d respostas"):format(nsnap, nans))
    end

    -- desfazer
    local d = Store.emptyData()
    d.words.a = { id = "a", lemma = "a", form = "a", created = 1, srs = Srs.newSrs(), updated = 1 }
    local t0 = 1781089200000
    Q.answer(d, "a", 3, t0, function() return "r1" end, function() return 0.5 end)
    eq("responder: aprendendo", d.words.a.srs.state, "learning")
    eq("responder: guarda a resposta", d.reviews.r1.wasNew, true)
    eq("responder: conta no dia", Q.counts(d, t0).doneToday, 1)
    eq("desfazer", Q.undo(d, t0 + 1000), true)
    eq("desfazer: volta a nova", d.words.a.srs.state, "new")
    eq("desfazer: resposta apagada", d.reviews.r1.deleted, true)
    eq("desfazer: não conta mais", Q.counts(d, t0).doneToday, 0)
    eq("desfazer sem respostas", Q.undo(d, t0 + 2000), false)
    print("bukvar_queue: fila igual à do app, responder e desfazer")
end

-- -------------------------------------------------- atualizador (lógica pura)
do
    local U = require("bukvar_update")
    eq("versão nova", U.isNewer("v0.2.0", "0.1.9"), true)
    eq("versão igual", U.isNewer("v0.1.0", "0.1.0"), false)
    eq("versão mais velha", U.isNewer("0.1.0", "0.1.1"), false)
    eq("1.10 > 1.9", U.isNewer("1.10.0", "1.9.3"), true)
    eq("0.1 = 0.1.0", U.isNewer("0.1", "0.1.0"), false)
    eq("dev nunca atualiza", U.isNewer("9.9.9", "dev"), false)
    eq("tag estranha não conta", U.isNewer("nightly", "0.1.0"), false)
    eq("dev é desenvolvimento", U.isDevInstall("dev", false), true)
    eq("com .git é desenvolvimento", U.isDevInstall("0.1.0", true), true)
    eq("versão de Release", U.isDevInstall("0.1.0", false), false)
    local rel = { tag_name = "v0.3.0", body = "notas", assets = {
        { name = "outro.zip", browser_download_url = "x" },
        { name = "bukvar.koplugin.zip", browser_download_url = "https://exemplo/bukvar.koplugin.zip" } } }
    local r = U.fromRelease(rel)
    eq("release: versão", r and r.version, "0.3.0")
    eq("release: url", r and r.url, "https://exemplo/bukvar.koplugin.zip")
    eq("release sem o zip", U.fromRelease({ tag_name = "v1.0.0", assets = {} }), nil)
    eq("pré-release ignorado", U.fromRelease({ tag_name = "v1.0.0", prerelease = true, assets = rel.assets }), nil)
    local l = U.fromLatestRedirect("https://github.com/alessandrosangalli/bukvar.koplugin/releases/tag/v0.4.1")
    eq("redirect: versão", l and l.version, "0.4.1")
    eq("redirect: url", l and l.url,
        "https://github.com/alessandrosangalli/bukvar.koplugin/releases/download/v0.4.1/bukvar.koplugin.zip")
    eq("redirect para outra coisa", U.fromLatestRedirect("https://github.com/login"), nil)
    eq("redirect sem tag de versão", U.fromLatestRedirect("https://github.com/x/y/releases/tag/nightly"), nil)
    eq("caminho do zip", U.targetPath("bukvar.koplugin/main.lua"), "main.lua")
    eq("caminho em subpasta", U.targetPath("bukvar.koplugin/a/b.lua"), "a/b.lua")
    eq("pasta não é arquivo", U.targetPath("bukvar.koplugin/"), nil)
    eq("fora da pasta do plugin", U.targetPath("outro/main.lua"), nil)
    eq("com ..", U.targetPath("bukvar.koplugin/../../x.lua"), nil)
    eq("absoluto", U.targetPath("/etc/passwd"), nil)
    eq("zip completo", U.looksComplete({ "main.lua", "_meta.lua", "bukvar_dict.lua", "README.md" }), true)
    eq("zip incompleto", U.looksComplete({ "main.lua", "_meta.lua" }), false)
    eq("checa na primeira vez", U.due(nil, 1000), true)
    eq("não checa antes de um dia", U.due(1000, 1000 + 3600), false)
    eq("checa depois de um dia", U.due(1000, 1000 + 86400), true)
    eq("relógio para trás", U.due(5000, 1000), true)
    print("bukvar_update: versões, Release, caminhos do zip")
end

-- -------------------------------------------------- dicionário (dict.ts e WordPanel do app)
do
    local ok, sqlite = pcall(require, "sqlite_ffi")
    if not ok then
        print("sem FFI/libsqlite3: pulando os casos do dicionário (" .. tostring(sqlite) .. ")")
        failures = failures + 1
    else
        local bd = require("bukvar_dict")
        local conn = sqlite.open("spec/mini-dict.sqlite")
        local dict = bd.new(conn, json.decode)
        local ref = json.read("spec/dict_ref.json")
        -- Os pedaços JSON do app guardam a tônica como posições sobre a chave (minúscula): o app mostra "москва́",
        -- o SQLite tem "Москва́". Nesses campos só a caixa pode diferir.
        local function eqCase(where, got, exp)
            if got and exp and got ~= exp and bd.lower(got) == exp then got = exp end
            eq(where, got, exp)
        end
        local function list(where, got, exp)
            eq(where .. " #", #got, #exp)
            for i = 1, math.max(#got, #exp) do eq(where .. "[" .. i .. "]", got[i], exp[i]) end
        end
        for _, c in ipairs(ref.cases) do
            local w = "busca '" .. c.input .. "'"
            local r, e = dict:lookup(c.input), c.lookup
            eq(w .. " word", r.word, e.word)
            eqCase(w .. " stressed", r.stressed, e.stressed)
            eq(w .. " ipa", r.ipa, e.ipa)
            eq(w .. " #analyses", #r.analyses, #e.analyses)
            for i, ea in ipairs(e.analyses) do
                local a = r.analyses[i] or { grammar = {} }
                eq(w .. " analyses[" .. i .. "].lemma", a.lemma, ea.lemma)
                eq(w .. " analyses[" .. i .. "].stressed", a.stressed, ea.stressed)
                eq(w .. " analyses[" .. i .. "] #grammar", #a.grammar, #ea.grammar)
                for j, g in ipairs(ea.grammar) do list(w .. " grammar " .. i .. "." .. j, a.grammar[j] or {}, g) end
            end
            eq(w .. " #entries", #r.entries, #e.entries)
            for i, ee in ipairs(e.entries) do
                local x = r.entries[i] or { senses = {} }
                for _, f in ipairs({ "lemma", "stressed", "pos", "ipa", "audio" }) do
                    eq(w .. " entries[" .. i .. "]." .. f, x[f], ee[f])
                end
                eq(w .. " entries[" .. i .. "] #senses", #x.senses, #ee.senses)
                for j, s in ipairs(ee.senses) do
                    eq(w .. " sense " .. i .. "." .. j .. " en", (x.senses[j] or {}).en, s.en)
                    eq(w .. " sense " .. i .. "." .. j .. " pt", (x.senses[j] or {}).pt, s.pt)
                end
            end
            local v, ev = bd.view(c.input, r), c.view
            for _, f in ipairs({ "mainLemma", "lemmaStressed", "showLemma", "meaning" }) do
                eq(w .. " view." .. f, v[f], ev[f])
            end
            eqCase(w .. " view.head", v.head, ev.head)
            eq(w .. " view.headIpa", v.headIpa, ev.headIpa)
            list(w .. " view.chips", v.chips, ev.chips)
            list(w .. " view.alsoGrammar", v.alsoGrammar, ev.alsoGrammar)
            list(w .. " view.otherLemmas", v.otherLemmas, ev.otherLemmas)
            -- o HTML sai sem erro e com a palavra
            local html = bd.html(c.input, r)
            checks = checks + 1
            if not html:find(bd.esc(v.head), 1, true) then fail(w .. " html", "sem o cabeçalho") end
        end
        eq("hasCyr книга", bd.hasCyr("книга"), true)
        eq("hasCyr hello", bd.hasCyr("hello"), false)
        eq("key ЁЛКА́", bd.key("ЁЛКА́"), "елка")
        conn:close()
        print(("dict_ref.json: %d buscas (fonte: %s)"):format(#ref.cases, ref.source))
    end
end

-- -------------------------------------------------- palavras salvas (bukvar_store.lua)
do
    local ok, sqlite = pcall(require, "sqlite_ffi")
    local Store = require("bukvar_store")
    local codec = { decode = json.decode, encode = json.encode }
    local n = 0
    local function uid() n = n + 1; return ("id%04d"):format(n) end

    -- frase em volta: os mesmos resultados do sentenceAround do app (src/lib/pdfText.ts)
    local frases = {
        { "Мы стали читать", "книги", "о старом замке. Она сказала, что ещё не видела", "Мы стали читать книги о старом замке." },
        { "старом замке. Она", "сказала,", "что ещё не видела Москвы. Потом", "Она сказала, что ещё не видела Москвы." },
        { "Смотри", "рис.", "5 и т. е. дальше. Конец", "Смотри рис. 5 и т. е. дальше." },
        { "Это было (см. рис. 3)", "интересно", "для всех… Потом пришёл", "Это было (см. рис. 3) интересно для всех…" },
        { "", "Начало", "текста без точки", "Начало текста без точки" },
        { "Он спросил: «Где ты?» Она", "ответила", "«Здесь». И ушла", "» Она ответила «Здесь»." },
        { "в 1990 г. он", "переехал", "в Москву! Там", "в 1990 г. он переехал в Москву!" },
    }
    for i, f in ipairs(frases) do eq("frase " .. i, Store.sentenceAround(f[1], f[2], f[3]), f[4]) end
    -- como o KOReader entrega o contexto: espaços nas pontas e a vírgula da palavra no começo do `after`
    eq("frase do KOReader", Store.sentenceAround("старом замке. Она ", "сказала", ", что ещё не видела Москвы. Потом "),
        "Она сказала, что ещё не видела Москвы.")
    eq("frase do KOReader 2", Store.sentenceAround("Мы стали читать ", "книги", " о старом замке. Она"),
        "Мы стали читать книги о старом замке.")

    -- salvar, duplicata, apagar
    local d = Store.emptyData()
    local id1, dup1 = Store.saveWord(d, { lemma = "книга", form = "книги", stressed = "кни́га", meaning = "livro",
        sentence = "Мы стали читать книги.", page = 3 }, 1000, uid)
    eq("salvar: id", id1, "id0001")
    eq("salvar: novo", dup1, false)
    local w = d.words[id1]
    eq("salvar: srs novo", w.srs.state, "new")
    eq("salvar: created", w.created, 1000)
    eq("salvar: updated", w.updated, 1000)
    eq("salvar: aiReviewed", w.aiReviewed, false)
    eq("salvar: sem tradução da frase", w.sentencePt, nil)
    local id2, dup2 = Store.saveWord(d, { lemma = "книга", form = "книгу" }, 2000, uid)
    eq("duplicata: mesmo id", id2, id1)
    eq("duplicata: avisa", dup2, true)
    local id3 = Store.saveWord(d, { lemma = "книга", form = "книга", bookId = "b1" }, 3000, uid)
    eq("outro livro: nova palavra", id3 ~= id1, true)
    d.reviews.r1 = { id = "r1", wordId = id1, ts = 1, grade = 3, wasNew = true, before = Srs.newSrs(), updated = 1 }
    Store.deleteWord(d, id1, 5000)
    eq("apagar: lápide", d.words[id1].deleted, true)
    eq("apagar: updated", d.words[id1].updated, 5000)
    eq("apagar: respostas também", d.reviews.r1.deleted, true)
    eq("apagar: lista", #Store.liveWords(d), 1)
    local id4, dup4 = Store.saveWord(d, { lemma = "книга", form = "книги" }, 6000, uid)
    eq("depois de apagar, salva de novo", dup4, false)
    eq("depois de apagar, outro id", id4 ~= id1, true)

    -- arquivo: ausente, ida e volta, estragado
    local tmp = os.tmpname()
    os.remove(tmp)
    local e = Store.load(tmp, codec)
    eq("arquivo ausente: dados vazios", e and e.app, "bukvar")
    eq("gravar", Store.save(tmp, d, codec), true)
    local back = Store.load(tmp, codec)
    eq("ida e volta: palavra", back.words[id4] and back.words[id4].lemma, "книга")
    eq("ida e volta: lápide", back.words[id1] and back.words[id1].deleted, true)
    eq("ida e volta: settings", back.settings.newLimit, 20)
    local f = io.open(tmp, "wb"); f:write("{ estragado"); f:close()
    local bad, err = Store.load(tmp, codec)
    eq("arquivo estragado: não lê", bad, nil)
    eq("arquivo estragado: erro", err ~= nil, true)
    local upd = Store.update(tmp, codec, function() return "mudou" end)
    eq("arquivo estragado: não sobrescreve", upd, nil)
    f = io.open(tmp, "rb"); eq("arquivo estragado: continua igual", f:read("*a"), "{ estragado"); f:close()
    os.remove(tmp)

    -- palavra a partir da busca, com suas traduções (mine) valendo mais que o dicionário
    if ok then
        local bd = require("bukvar_dict")
        local conn = sqlite.open("spec/mini-dict.sqlite")
        local dict = bd.new(conn, json.decode)
        local dd = Store.emptyData()
        local r = dict:lookup("сказал")
        local nw = Store.wordFromLookup(dd, "сказал", r, "Она сказала, что ещё не видела Москвы.", 7, nil)
        eq("da busca: lema", nw.lemma, "сказать")
        eq("da busca: forma", nw.form, "сказал")
        eq("da busca: tônica do lema", nw.stressed, "сказа́ть")
        eq("da busca: significado", nw.meaning, "dizer")
        eq("da busca: página", nw.page, 7)
        dd.mine["word:сказать"] = { kind = "word", key = "сказать", text = "falar (minha)", updated = 1 }
        dd.mine["sentence:она сказала, что еще не видела москвы."] =
            { kind = "sentence", key = "x", text = "Ela disse que ainda não tinha visto Moscou.", updated = 1 }
        nw = Store.wordFromLookup(dd, "сказал", r, "Она сказала, что ещё не видела Москвы.", 7, nil)
        eq("da busca: minha tradução da palavra", nw.meaning, "falar (minha)")
        eq("da busca: minha tradução da frase", nw.sentencePt, "Ela disse que ainda não tinha visto Moscou.")
        -- o arquivo que o app lê nos testes dele (src/lib/__fixtures__/koreader_bukvar.json)
        local sample = Store.emptyData()
        Store.saveWord(sample, Store.wordFromLookup(sample, "сказал", r, "Она сказала, что ещё не видела Москвы.", 7, nil),
            1797000000000, function() return "k0ead0000001" end)
        local r2 = dict:lookup("книги")
        Store.saveWord(sample, Store.wordFromLookup(sample, "книги", r2, nil, nil, nil), 1797000001000,
            function() return "k0ead0000002" end)
        Store.saveWord(sample, { lemma = "замок", form = "замке" }, 1797000002000, function() return "k0ead0000003" end)
        Store.deleteWord(sample, "k0ead0000003", 1797000003000)
        -- cartão de frase (sem tradução: o celular traduz)
        local sid, sdup = Store.saveSentence(sample, "  Мы стали читать\n книги о старом замке. ", nil, 3, nil,
            1797000004000, function() return "k0ead0000004" end)
        eq("frase: id", sid, "k0ead0000004")
        eq("frase: nova", sdup, false)
        eq("frase: texto limpo", sample.words[sid].lemma, "Мы стали читать книги о старом замке.")
        eq("frase: tipo", sample.words[sid].kind, "sentence")
        eq("frase: frase = lemma", sample.words[sid].sentence, sample.words[sid].lemma)
        eq("frase: aiReviewed", sample.words[sid].aiReviewed, false)
        local _, again = Store.saveSentence(sample, "Мы стали читать книги о старом замке.", "x", 3, nil, 1797000005000)
        eq("frase: não duplica", again, true)
        Store.save("spec/koreader_bukvar.json", sample, codec)
        conn:close()
    end
    print("bukvar_store: salvar, duplicata, apagar, arquivo, frase (igual ao app)")
end

-- ------------------------------------------------ frases: tônica e IPA iguais às do app (dict_ref.json, sentences)
do
    local ok, sqlite = pcall(require, "sqlite_ffi")
    local ref = json.read("spec/dict_ref.json")
    if ok and ref.sentences then
        local D = require("bukvar_dict")
        local d = D.new(sqlite.open("spec/mini-dict.sqlite"), json.decode)
        for _, c in ipairs(ref.sentences) do
            local r = d:stressSentence(c.input)
            eq("frase: tônica de " .. c.input, r.stressed, c.stressed)
            eq("frase: IPA de " .. c.input, r.ipa, c.ipa)
        end
        eq("frase: withCase ё", D.withCase("ещё", "еще́"), "ещё")
        eq("frase: withCase maiúscula", D.withCase("КНИГИ", "кни́ги"), "КНИ́ГИ")
        eq("frase: withCase uma sílaba", D.withCase("что", "что́"), "что")
        eq("frase: withCase letras diferentes", D.withCase("книгу", "кни́ги"), "книгу")
        print(("frases: %d iguais às do app"):format(#ref.sentences))
    end
end

-- ------------------------------------------------ traduções sem repetição (dedupePt, como o dict.ts do app)
do
    local D = require("bukvar_dict")
    eq("dedupe: repetidas", D.dedupePt("base, base, base"), "base")
    eq("dedupe: ordem", D.dedupePt("fundamentos, princípios essenciais, ABC, fundamentos, fundamentos"),
        "fundamentos, princípios essenciais, ABC")
    eq("dedupe: maiúsculas", D.dedupePt("Bovinos, bovinos"), "Bovinos")
    eq("dedupe: parênteses", D.dedupePt("de, de, de baixo (com substantivos abstratos; uma área plana, aberta; e exceções)"),
        "de, de baixo (com substantivos abstratos; uma área plana, aberta; e exceções)")
    eq("dedupe: vazios", D.dedupePt("ABC, "), "ABC")
    eq("dedupe: nulo", D.dedupePt(nil), nil)
    eq("dedupe: só vírgulas", D.dedupePt(" , "), nil)
    print("bukvar_dict: traduções sem repetição")
end

-- ------------------------------------------------ Google Drive e sincronização (com um Google falso)
-- O login por código, a renovação do token, o arquivo do app no Drive e a mesclagem nos dois sentidos.
do
    local GDrive = require("bukvar_gdrive")
    local Sync = require("bukvar_sync")
    local Store = require("bukvar_store")
    local Queue = require("bukvar_queue")
    local codec = { decode = json.decode, encode = json.encode }

    local function parseQuery(url)
        local q = {}
        for k, v in (url:match("%?(.*)$") or ""):gmatch("([^&=]+)=([^&]*)") do
            q[k] = v:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
        end
        return q
    end

    -- o Google falso: guarda arquivos e responde como a API (só o que o plugin usa)
    local G = { files = {}, nextId = 1, pending = 2, tokens = {}, refresh = { ["rt-1"] = true }, calls = {}, fail401 = 0 }
    local function newToken()
        local t = "at-" .. G.nextId
        G.nextId = G.nextId + 1
        G.tokens[t] = true
        return t
    end
    local function http(req)
        G.calls[#G.calls + 1] = req.method .. " " .. req.url:gsub("%?.*", "")
        local url, body = req.url, req.body
        if url == GDrive.DEVICE_URL then
            local f = parseQuery("?" .. body)
            if f.scope ~= GDrive.SCOPE or f.client_id ~= "cid" then return 400, '{"error":"invalid_scope"}' end
            return 200, json.encode({ device_code = "dev-1", user_code = "ABCD-EFGH",
                verification_url = "https://www.google.com/device", expires_in = 1800, interval = 5 })
        elseif url == GDrive.TOKEN_URL then
            local f = parseQuery("?" .. body)
            if f.client_secret ~= "sec" then return 401, '{"error":"invalid_client"}' end
            if f.grant_type == GDrive.GRANT_DEVICE then
                if G.denied then return 403, '{"error":"access_denied"}' end
                if G.pending > 0 then
                    G.pending = G.pending - 1
                    return 428, '{"error":"authorization_pending"}'
                end
                return 200, json.encode({ access_token = newToken(), expires_in = 3599, refresh_token = "rt-1" })
            elseif f.grant_type == "refresh_token" then
                if not G.refresh[f.refresh_token] then return 400, '{"error":"invalid_grant"}' end
                return 200, json.encode({ access_token = newToken(), expires_in = 3599 })
            end
            return 400, '{"error":"unsupported_grant_type"}'
        end
        local tok = (req.headers and req.headers.Authorization or ""):match("^Bearer (.+)$")
        if not tok or not G.tokens[tok] then return 401, '{"error":{"code":401}}' end
        if G.fail401 > 0 then
            G.fail401 = G.fail401 - 1
            G.tokens[tok] = nil
            return 401, '{"error":{"code":401}}'
        end
        if url:find(GDrive.FILES .. "?", 1, true) == 1 and req.method == "GET" then
            local q = parseQuery(url).q
            local out = {}
            for id, f in pairs(G.files) do
                local folder = f.mimeType == "application/vnd.google-apps.folder"
                local wantsFolder = q:find("mimeType='application/vnd.google-apps.folder'", 1, true) ~= nil
                local name = q:match("name='([^']+)'")
                if not f.trashed and f.app == "bukvar-app" and q:find("value='bukvar-app'", 1, true)
                    and folder == wantsFolder and (not name or f.name == name) then
                    out[#out + 1] = { id = id, name = f.name }
                end
            end
            return 200, json.encode({ files = out })
        elseif url:find(GDrive.FILES .. "?fields=id", 1, true) == 1 and req.method == "POST" then
            local m = json.decode(body)
            local id = "folder-" .. G.nextId
            G.nextId = G.nextId + 1
            G.files[id] = { name = m.name, mimeType = m.mimeType, app = m.appProperties.app }
            return 200, json.encode({ id = id })
        elseif url:find(GDrive.UPLOAD .. "?uploadType=multipart", 1, true) == 1 then
            local boundary = req.headers["Content-Type"]:match("boundary=(.+)$")
            local parts = {}
            local delim, i = "--" .. boundary, 1
            while true do
                local a, b = body:find(delim, i, true)
                if not a then break end
                if i > 1 then parts[#parts + 1] = body:sub(i, a - 3) end -- sem o \r\n antes do delimitador
                i = b + 3 -- pula o \r\n depois
            end
            local meta = json.decode(parts[1]:match("\r\n\r\n(.*)$"))
            local content = parts[2]:match("\r\n\r\n(.*)$")
            local id = "file-" .. G.nextId
            G.nextId = G.nextId + 1
            G.files[id] = { name = meta.name, mimeType = meta.mimeType, app = meta.appProperties.app,
                parent = meta.parents[1] or meta.parents["1"], content = content }
            return 200, json.encode({ id = id })
        end
        local id = url:match("/files/([^?/]+)%?")
        local f = id and G.files[id]
        if not f or f.trashed then return 404, '{"error":{"code":404}}' end
        if req.method == "GET" and url:find("alt=media", 1, true) then return 200, f.content end
        if req.method == "PATCH" and url:find("uploadType=media", 1, true) then
            f.content = body
            return 200, json.encode({ id = id })
        end
        return 400, "{}"
    end

    local clock = 1781100000000
    local saved = 0
    local state = {}
    local function newDrive()
        return GDrive.new{ http = http, decode = json.decode, encode = json.encode, clientId = "cid",
            clientSecret = "sec", state = state, now = function() return clock end,
            save = function() saved = saved + 1 end }
    end
    local drive = newDrive()

    -- login por código
    eq("drive: sem login", drive:signedIn(), false)
    local dev = drive:startLogin()
    eq("drive: código para digitar", dev and dev.user_code, "ABCD-EFGH")
    eq("drive: intervalo", dev and dev.interval, 5)
    eq("drive: esperando 1", drive:pollLogin(dev.device_code), "wait")
    eq("drive: esperando 2", drive:pollLogin(dev.device_code), "wait")
    eq("drive: entrou", drive:pollLogin(dev.device_code), "ok")
    eq("drive: refresh token guardado", state.refresh_token, "rt-1")
    eq("drive: estado gravado", saved > 0, true)
    G.denied = true
    local r, e = newDrive():pollLogin("dev-2")
    eq("drive: recusado", e, "denied")
    G.denied = nil

    -- primeira sincronização: cria a pasta e o arquivo do app, com o que há no Kindle
    local kindle = Store.emptyData()
    local idK = Store.saveWord(kindle, { lemma = "книга", form = "книги", meaning = "livro", sentence = "Мы читали книги." },
        clock, function() return "wk1" end)
    local merged, info = Sync.run(drive, kindle, codec, clock)
    eq("sync: primeira vez envia", info and info.pushed, true)
    eq("sync: primeira vez não muda o Kindle", info and info.localChanged, false)
    local nFolders, nFiles, file = 0, 0, nil
    for _, f in pairs(G.files) do
        if f.mimeType == "application/vnd.google-apps.folder" then nFolders = nFolders + 1
        else nFiles = nFiles + 1; file = f end
    end
    eq("sync: uma pasta Bukvar", nFolders, 1)
    eq("sync: um bukvar.json", nFiles, 1)
    eq("sync: nome e marca do app", file.name .. " " .. file.app, "bukvar.json bukvar-app")
    eq("sync: dentro da pasta", file.parent, state.folder_id)
    eq("sync: conteúdo é o do Kindle", json.decode(file.content).words.wk1.lemma, "книга")

    -- nada mudou: não envia de novo
    merged, info = Sync.run(drive, merged, codec, clock)
    eq("sync: sem mudanças não envia", info.pushed, false)

    -- o celular revisa a palavra e salva outra; o Kindle salva uma terceira no mesmo dia
    local phone = Store.normalize(json.decode(file.content))
    clock = clock + 60000
    Queue.answer(phone, "wk1", 3, clock, function() return "rv1" end)
    Store.saveWord(phone, { lemma = "дом", form = "дом", meaning = "casa" }, clock, function() return "wp1" end)
    file.content = json.encode(phone)
    clock = clock + 60000
    Store.saveWord(merged, { lemma = "кот", form = "кот", meaning = "gato" }, clock, function() return "wk2" end)
    local before = merged
    merged, info = Sync.run(drive, merged, codec, clock)
    eq("sync: trouxe a palavra do celular", merged.words.wp1 and merged.words.wp1.lemma, "дом")
    eq("sync: trouxe a revisão do celular", merged.words.wk1.srs.state, "learning")
    eq("sync: manteve a palavra do Kindle", merged.words.wk2 and merged.words.wk2.lemma, "кот")
    eq("sync: contou o que chegou", info.newWords .. "/" .. info.newReviews, "1/1")
    eq("sync: Kindle mudou", info.localChanged, true)
    eq("sync: enviou a mescla", info.pushed, true)
    local remote = json.decode(file.content)
    eq("sync: Drive tem as três", (remote.words.wk1 and 1 or 0) + (remote.words.wk2 and 1 or 0) + (remote.words.wp1 and 1 or 0), 3)
    eq("sync: Drive tem a revisão", remote.reviews.rv1 and remote.reviews.rv1.grade, 3)
    eq("sync: dados antigos intactos", before.words.wp1, nil)

    -- token vencido: renova pelo refresh token
    clock = clock + 2 * 3600 * 1000
    local oldTok = state.access_token
    merged, info = Sync.run(drive, merged, codec, clock)
    eq("drive: renovou o token", state.access_token ~= oldTok and state.access_token ~= nil, true)
    -- 401 no meio (token revogado no servidor): renova e tenta de novo
    G.fail401 = 1
    merged, info = Sync.run(drive, merged, codec, clock)
    eq("drive: 401 renova e segue", info ~= nil and type(info) == "table", true)

    -- arquivo apagado no Drive: cria de novo
    local fileId = state.file_id
    G.files[fileId].trashed = true
    merged, info = Sync.run(drive, merged, codec, clock)
    eq("sync: recriou o arquivo", state.file_id ~= fileId and G.files[state.file_id] ~= nil, true)
    eq("sync: arquivo novo com tudo", json.decode(G.files[state.file_id].content).words.wk2 ~= nil, true)

    -- JSON estragado no Drive: não sobrescreve
    G.files[state.file_id].content = "{ estragado"
    local m2, err2 = Sync.run(drive, merged, codec, clock)
    eq("sync: Drive estragado não é sobrescrito", m2 == nil and G.files[state.file_id].content, "{ estragado")
    eq("sync: erro explica", err2 and err2:find("JSON", 1, true) ~= nil, true)
    G.files[state.file_id].content = json.encode(merged)

    -- login revogado: pede para entrar de novo
    G.refresh["rt-1"] = nil
    state.access_token = nil
    local m3, err3 = Sync.run(drive, merged, codec, clock)
    eq("drive: revogado pede login", m3 == nil and err3, GDrive.AUTH)
    eq("drive: esqueceu o refresh token", state.refresh_token, nil)

    eq("drive: urlencode", GDrive.urlencode("a b='c'"), "a%20b%3D%27c%27")
    print("bukvar_gdrive / bukvar_sync: login por código, Drive, mesclagem nos dois sentidos")
end

-- -------------------------------------------------- palavras do baralho sublinhadas (bukvar_marks.lua)
do
    local Marks = require("bukvar_marks")
    local function word(lemma, srs, extra)
        local w = { lemma = lemma, srs = srs }
        for k, v in pairs(extra or {}) do w[k] = v end
        return w
    end
    eq("marks: nova", Marks.category(word("книга", { state = "new" })), "learning")
    eq("marks: sem srs", Marks.category(word("книга")), "learning")
    eq("marks: reaprendendo", Marks.category(word("книга", { state = "relearning", ivl = 30 })), "learning")
    eq("marks: revisão", Marks.category(word("книга", { state = "review", ivl = 20 })), "young")
    eq("marks: aprendida", Marks.category(word("книга", { state = "review", ivl = 21 })), "mature")

    local deck = Marks.deckIndex({
        a = word("Кни́га", { state = "review", ivl = 40 }),
        b = word("книга", { state = "learning" }),                       -- mesmo lema: manda o mais atrasado
        c = word("сталь", { state = "review", ivl = 3 }),
        d = word("замок", { state = "new" }, { deleted = true }),          -- apagada
        e = word("Мы стали читать.", { state = "new" }, { kind = "sentence" }), -- cartão de frase
    })
    eq("marks: chave sem acento", deck["книга"] ~= nil, true)
    eq("marks: mais atrasado manda", deck["книга"].cat, "learning")
    eq("marks: apagada fica de fora", deck["замок"], nil)
    eq("marks: frase fica de fora", deck["мы стали читать."], nil)

    eq("marks: core pontuação", Marks.core("«книги»,"), "книги")
    eq("marks: core hífen", Marks.core("(каким-то)"), "каким-то")
    eq("marks: core acento no fim", Marks.core("кни́ги."), "кни́ги")
    eq("marks: core latino", Marks.core("hello"), nil)

    -- com o índice ix_fl: dicionário imitado
    local formsOf = { ["книга"] = { "книги", "книгу", "книга" }, ["сталь"] = { "стали", "сталью" },
        ["стать"] = { "стали", "стал" } }
    local queries = 0
    local fake = { prepare = function(_, sql)
        local st = { rows = {}, i = 0 }
        function st:step()
            if sql:find("sqlite_master", 1, true) then
                if self.i == 0 then self.i = 1; return { 1 } end
                return nil
            end
            self.i = self.i + 1
            local r = self.rows[self.i]
            return r and { r } or nil
        end
        function st:reset() self.i = 0 end
        function st:clearbind() end
        function st:bind1(_, k) queries = queries + 1; self.rows = formsOf[k] or {} end
        function st:close() end
        return st
    end }
    local m = Marks.newMatcher(fake)
    eq("marks: índice achado", m.complete, true)
    m:setDeck(deck)
    eq("marks: forma flexionada", (m:match("книгу,")), deck["книга"])
    eq("marks: maiúscula e ё", select(2, m:match("Книги")), "книга")
    eq("marks: homógrafo do baralho", select(2, m:match("стали")), "сталь")
    eq("marks: fora do baralho", m:match("читать"), nil)
    local before = queries
    m:match("читать"); m:match("книги")
    eq("marks: página sem SQLite", queries, before)
    -- stать entra com traço mais forte: стали passa para ele; sai do baralho, volta para сталь
    local deck2 = {}
    for k, v in pairs(deck) do deck2[k] = v end
    deck2["стать"] = { cat = "learning", word = word("стать") }
    m:setDeck(deck2)
    eq("marks: só carrega o lema novo", queries, before + 1)
    eq("marks: forma de dois lemas, traço mais forte", select(2, m:match("стали")), "стать")
    m:setDeck(deck)
    eq("marks: lema removido", select(2, m:match("стали")), "сталь")
    eq("marks: forma só do removido", m:match("стал"), nil)

    -- sem o índice (dicionário de antes): pergunta ao SQLite de verdade e guarda
    local okS, sqlite = pcall(require, "sqlite_ffi")
    if okS then
        local m2 = Marks.newMatcher(sqlite.open("spec/mini-dict.sqlite"))
        eq("marks: sem índice", m2.complete, false)
        m2:setDeck(deck)
        eq("marks: sem índice, forma flexionada", select(2, m2:match("книги")), "книга")
        eq("marks: sem índice, o próprio lema", select(2, m2:match("сталь")), "сталь")
        eq("marks: sem índice, fora", m2:match("читать"), nil)
    end

    -- linha do popup
    local now = os.time{ year = 2026, month = 12, day = 14, hour = 10 } * 1000
    local DAY = 86400000
    eq("marks: status nova", Marks.status(word("x", { state = "new" }), now), "No seu baralho: nova, ainda não revisada")
    eq("marks: status atrasada", Marks.status(word("x", { state = "review", ivl = 3, due = now - 1 }), now),
        "No seu baralho: em revisão · para revisar agora")
    eq("marks: status hoje", Marks.status(word("x", { state = "learning", due = now + 600000 }), now),
        "No seu baralho: aprendendo · volta hoje")
    eq("marks: status amanhã", Marks.status(word("x", { state = "review", ivl = 1, due = now + DAY }), now),
        "No seu baralho: em revisão · volta amanhã")
    eq("marks: status dias", Marks.status(word("x", { state = "review", ivl = 30, due = now + 30 * DAY }), now),
        "No seu baralho: aprendida · volta em 30 dias")
    print("bukvar_marks: categorias, baralho, formas e linha do popup")
end

-- -------------------------------------------------- main.lua com imitações do KOReader
-- Confere a ligação com o ReaderDictionary sem o KOReader: resultado do Bukvar no topo, troca do "sem resultados",
-- HTML devolvido antes de mostrar, lemas para os outros dicionários e o interruptor do menu.
do
    local ok, sqlite = pcall(require, "sqlite_ffi")
    if ok then
        local settings = {}
        _G.G_reader_settings = {
            nilOrTrue = function(_, k) return settings[k] == nil or settings[k] == true end,
            saveSetting = function(_, k, v) settings[k] = v end,
            readSetting = function(_, k) return settings[k] end,
        }
        local function extend(base, t)
            t = t or {}
            return setmetatable(t, { __index = base })
        end
        local WC = {}
        WC.extend = extend
        local stubs = {
            datastorage = { getDataDir = function() return "spec/fakehome" end },
            ["ui/widget/infomessage"] = { new = function(_, t) return t end },
            ["ui/uimanager"] = { show = function() end, scheduleIn = function() end },
            ["ui/widget/container/widgetcontainer"] = WC,
            ["libs/libkoreader-lfs"] = { attributes = function(p, what)
                return (p == "spec/fakehome/bukvar/bukvar-dict.sqlite") and "file" or nil
            end },
            logger = { warn = function() end, dbg = function() end },
            gettext = function(s) return s end,
            ["ui/widget/confirmbox"] = { new = function(_, t) return t end },
            ["ui/widget/notification"] = { new = function(_, t) return t end },
            ["ui/network/manager"] = { isWifiOn = function() return false end, isConnected = function() return false end,
                runWhenOnline = function(_, f) f() end },
            util = { makePath = function() end, diskUsage = function() return {} end },
            ["ffi/util"] = { purgeDir = function() end, copyFile = function() end, template = function(s, ...)
                local args = { ... }
                return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
            end },
            ["lua-ljsqlite3/init"] = { open = function() return sqlite.open("spec/mini-dict.sqlite") end },
            rapidjson = { decode = json.decode },
        }
        -- widgets da tela de revisão: só precisam existir para o main.lua carregar
        local function widgetStub()
            local W = {}
            W.extend = extend
            W.new = function(_, t) return setmetatable(t or {}, { __index = W }) end
            return W
        end
        for _, name in ipairs({ "ffi/blitbuffer", "ui/widget/buttontable", "ui/widget/container/framecontainer",
            "ui/geometry", "ui/widget/container/inputcontainer", "ui/widget/scrollhtmlwidget", "ui/size",
            "ui/widget/titlebar", "ui/widget/verticalgroup" }) do
            stubs[name] = widgetStub()
        end
        stubs.device = { screen = { getWidth = function() return 600 end, getHeight = function() return 800 end,
            scaleBySize = function(_, x) return x end } }
        stubs.dispatcher = { registerAction = function() end }
        for name, mod in pairs(stubs) do package.loaded[name] = mod end

        local Bukvar = require("main")
        local menuOwner, saveBtn
        local rd = {
            startSdcv = function(_, word)
                if word == "книги" then
                    return { { dict = "Outro", word = "книга", definition = "livro (outro)" } }
                end
                return { { dict = "Not available", word = word, definition = "No results.", no_result = true } }
            end,
            showDict = function(_, word, results) return word, results end,
            addToDictButtons = function(_, spec) saveBtn = spec end,
        }
        local registered
        local plugin = setmetatable({
            ui = {
                menu = { registerToMainMenu = function(_, p) menuOwner = p end },
                languagesupport = { registerPlugin = function(_, p) registered = p end },
                dictionary = rd,
            },
        }, { __index = Bukvar })
        plugin:init()
        eq("main: menu registrado", menuOwner, plugin)
        eq("main: suporte a idioma registrado", registered, plugin)

        local res = rd:startSdcv("книги", nil, false)
        eq("main: Bukvar no topo", res[1].dict, "Bukvar")
        eq("main: outros dicionários depois", res[2] and res[2].dict, "Outro")
        eq("main: fora do baralho, botão salvar aparece", saveBtn.show_func({ results = res }), true)
        -- palavra já no baralho: mostra o estado no topo e esconde o botão salvar
        local origDeckStatus = Bukvar.deckStatus
        Bukvar.deckStatus = function() return "No seu baralho: nova, ainda não revisada" end
        local resInDeck = rd:startSdcv("книги", nil, false)
        Bukvar.deckStatus = origDeckStatus
        eq("main: no baralho, marca bukvar_in_deck", resInDeck[1].bukvar_in_deck, true)
        eq("main: no baralho, botão salvar escondido", saveBtn.show_func({ results = resInDeck }), false)
        -- o ReaderDictionary tira as tags de resultados que não vêm de um .ifo HTML; showDict devolve o HTML
        res[1].definition, res[1].is_html = "texto sem tags", false
        local _, shown = rd:showDict("книги", res)
        eq("main: HTML devolvido", shown[1].is_html, true)
        eq("main: HTML com a tônica", shown[1].definition:find("кни́ги", 1, true) ~= nil, true)
        eq("main: HTML com o sentido", shown[1].definition:find("livro", 1, true) ~= nil, true)

        -- sem dicionários instalados: o ReaderDictionary chama showDict direto com um aviso
        local nope = { { dict = "Not available", word = "сказал", definition = "There are no enabled dictionaries.",
            no_result = true, lookup_cancelled = false } }
        _, shown = rd:showDict("сказал", nope)
        eq("main: sem dicionários, Bukvar no lugar do aviso", shown[1].dict, "Bukvar")
        eq("main: sem dicionários, com HTML", shown[1].is_html, true)
        local cancelled = { { dict = "Not available", word = "книги", definition = "interrupted", no_result = true,
            lookup_cancelled = true } }
        _, shown = rd:showDict("книги", cancelled)
        eq("main: busca interrompida fica como estava", shown[1].dict, "Not available")

        res = rd:startSdcv("стали", nil, false)
        eq("main: troca o 'sem resultados'", #res, 1)
        eq("main: troca o 'sem resultados' (dict)", res[1].dict, "Bukvar")

        res = rd:startSdcv("hello", nil, false)
        eq("main: palavra não russa fica como estava", res[1].no_result, true)
        res = rd:startSdcv("фывапролд", nil, false)
        eq("main: palavra fora do dicionário fica como estava", res[1].no_result, true)

        local lemmas = plugin:onWordLookup({ text = "стали" })
        eq("main: lemas para os outros dicionários", lemmas and table.concat(lemmas, ","), "стать,сталь")
        eq("main: lema de palavra já no dicionário", plugin:onWordLookup({ text = "книга" }), nil)

        local items = {}
        plugin:addToMainMenu(items)
        local sub = items.bukvar.sub_item_table_func()
        eq("main: menu começa pela revisão", sub[1].text_func ~= nil and sub[2].text_func ~= nil, true)
        local toggle
        for _, it in ipairs(sub) do if it.text == "Mostrar o Bukvar no dicionário" then toggle = it end end
        local driveItem
        for _, it in ipairs(sub) do if it.text and it.text:find("Google Drive", 1, true) then driveItem = it end end
        eq("main: menu do Google Drive", driveItem ~= nil, true)
        local marksItem
        for _, it in ipairs(sub) do if it.text == "Sublinhar palavras do baralho" then marksItem = it end end
        eq("main: menu do sublinhado", marksItem ~= nil and marksItem.checked_func(), true)
        marksItem.callback()
        eq("main: sublinhado desligado pelo menu", plugin:marksEnabled(), false)
        marksItem.callback()
        eq("main: sem cliente OAuth, avisa", driveItem.sub_item_table_func()[1].enabled, false)
        toggle.callback()
        eq("main: desligado pelo menu", plugin:isEnabled(), false)
        res = rd:startSdcv("стали", nil, false)
        eq("main: desligado não mexe nos resultados", res[1].no_result, true)
        toggle.callback()
        eq("main: religado", plugin:isEnabled(), true)
        eq("main: patch só uma vez", (function() plugin:patchDictionary(); return rd._bukvar_patched end)(), true)
        print("main.lua: ligação com o ReaderDictionary (imitado)")
    end
end

print(("%d verificações, %d falhas"):format(checks, failures))
if failures > 0 then os.exit(1) end
