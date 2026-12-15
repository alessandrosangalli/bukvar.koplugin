--[[--
Busca no dicionário do Bukvar (bukvar-dict.sqlite), portada de `src/lib/dict.ts` e `src/lib/text.ts` do app.

Sem dependências do KOReader: recebe uma conexão SQLite com a interface do lua-ljsqlite3
(`conn:prepare(sql)`, `stmt:bind1(i, v)`, `stmt:step()`, `stmt:reset()`, `stmt:clearbind()`) e uma função que lê
JSON. Os testes (`spec/run.lua`) comparam o resultado com o do app para centenas de palavras.

@module bukvar_dict
]]

local M = {}

-- ------------------------------------------------------------------- texto
local ACUTE, GRAVE = "\204\129", "\204\128" -- U+0301, U+0300 (acento tônico)

--- Minúsculas para ASCII e cirílico (U+0400–U+042F), que é o que importa aqui. O KOReader pode trocar por
--- Utf8Proc.lowercase (`M.lower = ...`), que cobre todo o Unicode.
function M.lowerBasic(s)
    s = s:gsub("[A-Z]", string.lower)
    -- А–П (D0 90–9F) → а–п (D0 B0–BF)
    s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)
    -- Р–Я (D0 A0–AF) → р–я (D1 80–8F)
    s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)
    -- Ѐ–Џ (D0 80–8F) → ѐ–џ (D1 90–9F)
    s = s:gsub("\208([\128-\143])", function(c) return "\209" .. string.char(c:byte() + 16) end)
    return s
end
M.lower = M.lowerBasic

local function trim(s)
    -- espaços ASCII e o espaço inseparável (U+00A0), como o trim() do JS faz com os mais comuns
    repeat
        local before = s
        s = s:gsub("^[%s]+", ""):gsub("[%s]+$", ""):gsub("^\194\160", ""):gsub("\194\160$", "")
    until s == before
    return s
end
M.trim = trim

--- Chave de busca: minúsculas, sem acento tônico, ё → е (text.ts: key).
function M.key(s)
    s = M.lower(s):gsub(ACUTE, ""):gsub(GRAVE, ""):gsub("ё", "е")
    return trim(s)
end

local function hasAcute(s) return s:find(ACUTE, 1, true) ~= nil end

local function split(s, sep)
    local out = {}
    for part in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = part end
    return out
end

-- ------------------------------------------------- gramática em português (dict.ts)
M.TAGS_PT = {
    nominative = "nominativo", genitive = "genitivo", dative = "dativo", accusative = "acusativo",
    instrumental = "instrumental", prepositional = "preposicional", vocative = "vocativo",
    partitive = "genitivo partitivo", locative = "locativo",
    singular = "singular", plural = "plural",
    masculine = "masculino", feminine = "feminino", neuter = "neutro",
    perfective = "perfectivo", imperfective = "imperfectivo",
    present = "presente", past = "passado", future = "futuro",
    ["first-person"] = "1ª pessoa", ["second-person"] = "2ª pessoa", ["third-person"] = "3ª pessoa",
    imperative = "imperativo", infinitive = "infinitivo", active = "voz ativa", passive = "voz passiva",
    animate = "animado", inanimate = "inanimado", comparative = "comparativo", superlative = "superlativo",
    ["short-form"] = "forma curta", diminutive = "diminutivo", augmentative = "aumentativo",
    colloquial = "coloquial", obsolete = "obsoleto", archaic = "arcaico", rare = "raro",
    reflexive = "reflexivo", possessive = "possessivo", relational = "relacional",
}
-- a ordem de exibição é a ordem de declaração em dict.ts
local ORDER = {}
for i, t in ipairs({
    "nominative", "genitive", "dative", "accusative", "instrumental", "prepositional", "vocative", "partitive",
    "locative", "singular", "plural", "masculine", "feminine", "neuter", "perfective", "imperfective", "present",
    "past", "future", "first-person", "second-person", "third-person", "imperative", "infinitive", "active",
    "passive", "animate", "inanimate", "comparative", "superlative", "short-form", "diminutive", "augmentative",
    "colloquial", "obsolete", "archaic", "rare", "reflexive", "possessive", "relational",
}) do ORDER[t] = i end

M.POS_PT = {
    noun = "substantivo", verb = "verbo", adj = "adjetivo", adv = "advérbio", prep = "preposição",
    conj = "conjunção", pron = "pronome", particle = "partícula", num = "numeral", intj = "interjeição",
    name = "nome próprio", phrase = "expressão", prep_phrase = "locução", det = "determinante",
    suffix = "sufixo", prefix = "prefixo", abbrev = "abreviação", proverb = "provérbio",
    participle = "particípio", ["adverbial participle"] = "gerúndio (деепричастие)",
}

--- "genitive,singular" → {"genitivo", "singular"}, na ordem de sempre.
function M.tagsPt(tags)
    local set, list = {}, {}
    for _, t in ipairs(split(tags, ",")) do
        if t ~= "" and not set[t] then set[t] = true; list[#list + 1] = t end
    end
    local pos
    if set.participle then
        pos = set.adverbial and M.POS_PT["adverbial participle"] or M.POS_PT.participle
        set.participle, set.adverbial = nil, nil
    end
    local keep = {}
    for _, t in ipairs(list) do
        if set[t] and M.TAGS_PT[t] then keep[#keep + 1] = t end
    end
    table.sort(keep, function(a, b) return ORDER[a] < ORDER[b] end)
    local out = {}
    if pos then out[1] = pos end
    for _, t in ipairs(keep) do out[#out + 1] = M.TAGS_PT[t] end
    return out
end

--- Junta formas sem etiqueta de caso a outras mais completas (ex.: "genitive" e "genitive,singular").
function M.tagSets(sets)
    local uniq, seen = {}, {}
    for _, t in ipairs(sets) do
        if t ~= "" and not seen[t] then seen[t] = true; uniq[#uniq + 1] = t end
    end
    local parts = {}
    for _, t in ipairs(uniq) do
        local p = {}
        for _, x in ipairs(split(t, ",")) do p[x] = true end
        parts[t] = { set = p, n = #split(t, ",") }
    end
    local out = {}
    for _, t in ipairs(uniq) do
        local a = parts[t]
        local covered = false
        for _, u in ipairs(uniq) do
            local b = parts[u]
            if u ~= t and b.n > a.n then
                local all = true
                for x in pairs(a.set) do
                    if not b.set[x] then all = false; break end
                end
                if all then covered = true; break end
            end
        end
        if not covered then out[#out + 1] = t end
    end
    return out
end

-- --------------------------------------------------------------------- busca
local Dict = {}
Dict.__index = Dict

--- `conn`: conexão lua-ljsqlite3 aberta em bukvar-dict.sqlite; `decode`: JSON → tabela (null pode vir como nil ou
--- como um sentinela, os dois são tratados como ausente).
function M.new(conn, decode)
    local self = setmetatable({ conn = conn, decode = decode }, Dict)
    -- a coluna ipa existe desde a versão 2 do dicionário; nas anteriores, a pronúncia fica de fora
    local ok, stmt = pcall(conn.prepare, conn, "SELECT lemma_key, stressed, tags, ipa FROM forms WHERE key = ? ORDER BY rank")
    self.qForms = ok and stmt or conn:prepare("SELECT lemma_key, stressed, tags FROM forms WHERE key = ? ORDER BY rank")
    self.qEntries = conn:prepare("SELECT stressed, pos, ipa, audio, senses FROM entries WHERE key = ? ORDER BY rowid")
    return self
end

local function str(v) return type(v) == "string" and v or nil end

function Dict:rows(stmt, k)
    stmt:reset()
    stmt:clearbind()
    stmt:bind1(1, k)
    local out = {}
    while true do
        local row = stmt:step()
        if not row then break end
        local copy = {}
        for i = 1, 5 do copy[i] = row[i] end
        out[#out + 1] = copy
    end
    return out
end

--[[--
Tira da tradução as palavras repetidas e vazias ("base, base, base" → "base"), como dedupePt do dict.ts do app:
só as vírgulas fora de parênteses; a ordem e a primeira grafia ficam.
]]
function M.dedupePt(pt)
    if not pt then return nil end
    local items, depth, start = {}, 0, 1
    for i = 1, #pt do
        local c = pt:sub(i, i)
        if c == "(" then depth = depth + 1
        elseif c == ")" then depth = math.max(0, depth - 1)
        elseif c == "," and depth == 0 then
            items[#items + 1] = pt:sub(start, i - 1)
            start = i + 1
        end
    end
    items[#items + 1] = pt:sub(start)
    local seen, out = {}, {}
    for _, it in ipairs(items) do
        local t = trim(it)
        local k = M.lower(t)
        if t ~= "" and not seen[k] then
            seen[k] = true
            out[#out + 1] = t
        end
    end
    if #out == 0 then return nil end
    return table.concat(out, ", ")
end

function Dict:getEntries(lemmaKey)
    local out = {}
    for _, r in ipairs(self:rows(self.qEntries, lemmaKey)) do
        local senses = {}
        for _, s in ipairs(self.decode(r[5] or "[]") or {}) do
            senses[#senses + 1] = { en = str(s[1]) or "", pt = M.dedupePt(str(s[2])) }
        end
        out[#out + 1] = { lemma = lemmaKey, stressed = r[1], pos = r[2], ipa = str(r[3]), audio = str(r[4]), senses = senses }
    end
    return out
end

--- Tira ¬ e hífens soltos nas pontas (como dict.ts).
local function stripDashes(s)
    repeat
        local before = s
        s = s:gsub("^%-", ""):gsub("%-$", ""):gsub("^\194\172", ""):gsub("\194\172$", "")
    until s == before
    return s
end

--[[--
Busca uma palavra como o app: `{word, stressed, analyses = {{lemma, stressed, grammar}}, entries = {...}}`.
`grammar` é uma lista de linhas, cada uma uma lista de etiquetas em português.
]]
function Dict:lookup(raw)
    local word = stripDashes(trim(raw))
    local k = M.key(word)
    local stressed, ipa
    local analyses = {}
    for _, f in ipairs(self:rows(self.qForms, k)) do
        local lemma = f[1] or k
        if lemma == "" then lemma = k end
        local formStressed = f[2] or k
        local formIpa = str(f[4])
        if not stressed and hasAcute(formStressed) then
            stressed = formStressed
            ipa = formIpa -- a pronúncia da mesma análise que deu a tônica
        end
        ipa = ipa or formIpa
        local sets = M.tagSets(self.decode(f[3] or "[]") or {})
        local grammar = {}
        for _, s in ipairs(sets) do
            local g = M.tagsPt(s)
            if #g > 0 then grammar[#grammar + 1] = g end
        end
        analyses[#analyses + 1] = { lemma = lemma, stressed = lemma == k and formStressed or lemma, grammar = grammar }
    end

    local lemmas, hasK = {}, false
    for _, a in ipairs(analyses) do
        lemmas[#lemmas + 1] = a.lemma
        if a.lemma == k then hasK = true end
    end
    if not hasK then lemmas[#lemmas + 1] = k end -- o próprio verbete (formas com entrada própria)
    local entries = {}
    for i = 1, math.min(4, #lemmas) do
        for _, e in ipairs(self:getEntries(lemmas[i])) do entries[#entries + 1] = e end
    end

    -- tônica e grafia do lema vindas do verbete
    for _, a in ipairs(analyses) do
        for _, e in ipairs(entries) do
            if e.lemma == a.lemma then a.stressed = e.stressed; break end
        end
    end
    if not stressed then
        for _, e in ipairs(entries) do
            if M.key(e.stressed) == k then stressed = e.stressed; break end
        end
    end
    return { word = word, stressed = stressed, ipa = ipa, analyses = analyses, entries = entries }
end

--- Significado curto para salvar no vocabulário: as três primeiras acepções em português.
function M.shortMeaning(e)
    if not e then return "" end
    local out = {}
    for i = 1, math.min(3, #e.senses) do
        out[#out + 1] = e.senses[i].pt or e.senses[i].en
    end
    return table.concat(out, "; ")
end

-- ------------------------------------------------- pronúncia de uma frase (cartões de frase)
-- Igual ao src/lib/sentence.ts do app: a tônica do dicionário em cada palavra (com as maiúsculas do texto) e a
-- IPA da frase juntando a de cada palavra.

local ACUTE_B, GRAVE_B = "\204\129", "\204\128" -- U+0301, U+0300

--- Os caracteres UTF-8 de `s`.
local function chars(s)
    local out = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = ch end
    return out
end

local function isAccent(ch) return ch == ACUTE_B or ch == GRAVE_B end
local function isCyr(ch) return #ch == 2 and ch:byte(1) >= 208 and ch:byte(1) <= 211 end
local function isE(ch) return ch == "е" or ch == "ё" end
local VOWEL = {}
for _, v in ipairs(chars("аеёиоуыэюяАЕЁИОУЫЭЮЯ")) do VOWEL[v] = true end

--- Maiúscula de uma letra cirílica minúscula (а–я, ё).
local function upper1(ch)
    if ch == "ё" then return "Ё" end
    local a, b = ch:byte(1, 2)
    if a == 208 and b >= 176 and b <= 191 then return string.char(208, b - 32) end
    if a == 209 and b >= 128 and b <= 143 then return string.char(208, b + 32) end
    return ch
end

local function stripAccents(s) return (s:gsub(ACUTE_B, ""):gsub(GRAVE_B, "")) end
M.stripAccents = stripAccents

--- `Книги` + `кни́ги` → `Кни́ги` (withCase do app).
function M.withCase(orig, stressed)
    local o = chars(stripAccents(orig))
    local i, out = 0, {}
    for _, ch in ipairs(chars(stressed)) do
        if isAccent(ch) then
            out[#out + 1] = ch
        else
            i = i + 1
            local c = o[i]
            if not c then return orig end
            local lc = M.lower(c)
            ch = M.lower(ch) -- o dicionário às vezes guarda nomes próprios com maiúscula (Москвы́)
            if lc ~= ch and not (isE(lc) and isE(ch)) then return orig end
            local letter = (isE(ch) and (lc == "ё" or ch == "ё")) and "ё" or ch
            out[#out + 1] = (c ~= lc) and upper1(letter) or letter
        end
    end
    if i ~= #o then return orig end
    local res = table.concat(out)
    local vowels = 0
    for _, ch in ipairs(chars(res)) do if VOWEL[ch] then vowels = vowels + 1 end end
    if res:find("ё", 1, true) or res:find("Ё", 1, true) or vowels <= 1 then res = stripAccents(res) end
    return res
end

--- Separa a frase em {texto, palavra, texto, palavra, ..., texto} (palavras cirílicas, hífen no meio).
function M.splitWords(s)
    local cs = chars(s)
    local parts, buf, word = {}, {}, {}
    local function flushText() parts[#parts + 1] = table.concat(buf); buf = {} end
    local i = 1
    while i <= #cs do
        local ch = cs[i]
        if isCyr(ch) or (isAccent(ch) and #word > 0) then
            if #word == 0 then flushText() end
            word[#word + 1] = ch
        elseif ch == "-" and #word > 0 and cs[i + 1] and isCyr(cs[i + 1]) then
            word[#word + 1] = ch
        else
            if #word > 0 then parts[#parts + 1] = table.concat(word); word = {} end
            buf[#buf + 1] = ch
        end
        i = i + 1
    end
    if #word > 0 then
        parts[#parts + 1] = table.concat(word)
        parts[#parts + 1] = ""
    else
        flushText()
    end
    if #parts % 2 == 0 then parts[#parts + 1] = "" end
    return parts
end

local function bare(ipa) return trim((ipa:gsub("^%s*%[", ""):gsub("%]%s*$", ""))) end

--- {stressed, ipa} da frase (ipa nil se nenhuma palavra tiver pronúncia), como stressSentence do app.
function Dict:stressSentence(sentence)
    local parts = M.splitWords(sentence)
    local ipa, any = {}, false
    for i = 2, #parts, 2 do
        local w = parts[i]
        local r = self:lookup(w)
        if r.stressed then parts[i] = M.withCase(w, r.stressed) end
        if r.ipa then
            ipa[#ipa + 1] = bare(r.ipa)
            any = true
        else
            local bits, pieces = {}, {}
            if w:find("-", 1, true) then
                for p in w:gmatch("[^-]+") do pieces[#pieces + 1] = p end
            else
                pieces[1] = w
            end
            for _, p in ipairs(pieces) do
                local rp = (p == w) and r or self:lookup(p)
                if rp.ipa then any = true end
                bits[#bits + 1] = rp.ipa and bare(rp.ipa) or stripAccents(M.lower(p))
            end
            ipa[#ipa + 1] = table.concat(bits, "-")
        end
    end
    return { stressed = table.concat(parts), ipa = any and ("[" .. table.concat(ipa, " ") .. "]") or nil }
end

-- ------------------------------------------------------ o que o painel mostra
--- Os mesmos cálculos do WordPanel do app: cabeçalho, lema, etiquetas, outras análises.
function M.view(word, r)
    local a0 = r.analyses[1]
    local mainLemma = a0 and a0.lemma or M.key(word)
    local mainEntry
    for _, e in ipairs(r.entries) do
        if e.lemma == mainLemma then mainEntry = e; break end
    end
    mainEntry = mainEntry or r.entries[1]
    local head = r.stressed or word
    local lemmaStressed
    if mainEntry and mainEntry.lemma == mainLemma then lemmaStressed = mainEntry.stressed
    else lemmaStressed = a0 and a0.stressed or mainLemma end
    local showLemma = a0 ~= nil and M.key(lemmaStressed) ~= M.key(head)
    -- pronúncia: a do Wiktionary quando a forma é o próprio verbete (mesma tônica), senão a gerada
    local headIpa = r.ipa
    if mainEntry and mainEntry.ipa and M.lower(mainEntry.stressed) == M.lower(head) then headIpa = mainEntry.ipa end
    local pos = mainEntry and (M.POS_PT[mainEntry.pos] or mainEntry.pos) or nil
    local grammar = a0 and a0.grammar or {}
    local g0 = grammar[1]
    local chips = {}
    local isParticiple = false
    for _, g in ipairs(g0 or {}) do
        if g:find("particípio", 1, true) or g:find("gerúndio", 1, true) then isParticiple = true end
    end
    if not isParticiple and pos then chips[1] = pos end
    for _, g in ipairs(g0 or {}) do chips[#chips + 1] = g end
    local also = {}
    for i = 2, #grammar do also[#also + 1] = table.concat(grammar[i], " ") end
    local others, seen = {}, {}
    for i = 2, #r.analyses do
        local l = r.analyses[i].stressed
        if M.key(l) ~= mainLemma and not seen[l] then seen[l] = true; others[#others + 1] = l end
    end
    return {
        mainLemma = mainLemma, mainEntry = mainEntry, head = head, headIpa = headIpa, lemmaStressed = lemmaStressed,
        showLemma = showLemma, chips = chips, alsoGrammar = also, otherLemmas = others,
        meaning = mainEntry and M.shortMeaning(mainEntry) or "",
    }
end

-- --------------------------------------------------- HTML para o popup do KOReader
local function esc(s)
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end
M.esc = esc

M.CSS = [[
div, li, ol { text-align: left; }
.head { font-size: 1.4em; font-weight: bold; }
.lemma { margin-top: 0.1em; }
.chips { margin-top: 0.3em; }
.alt { color: #444; font-size: 0.9em; margin-top: 0.2em; }
.entry { margin-top: 0.6em; }
.ipa { color: #444; }
.deck { font-size: 0.85em; margin-bottom: 0.4em; }
.en { color: #555; font-size: 0.85em; }
ol { margin-top: 0.2em; padding-left: 1.4em; }
]]

--- Resultado da busca como HTML para o DictQuickLookup (os mesmos blocos do painel do app).
function M.html(word, r)
    local v = M.view(word, r)
    local h = { '<div class="head">' .. esc(v.head) .. "</div>" }
    if v.headIpa then h[#h + 1] = '<div class="ipa">' .. esc(v.headIpa) .. "</div>" end
    if v.showLemma then
        h[#h + 1] = '<div class="lemma">forma de dicionário: <b>' .. esc(v.lemmaStressed) .. "</b></div>"
    end
    if #v.chips > 0 then
        -- etiquetas separadas por "·" (o HTML do popup do KOReader não desenha bordas em <span>)
        local c = {}
        for _, g in ipairs(v.chips) do c[#c + 1] = esc(g) end
        h[#h + 1] = '<div class="chips">' .. table.concat(c, " · ") .. "</div>"
    end
    if #v.alsoGrammar > 0 then
        h[#h + 1] = '<div class="alt">ou também: ' .. esc(table.concat(v.alsoGrammar, " · ")) .. "</div>"
    end
    if #v.otherLemmas > 0 then
        h[#h + 1] = '<div class="alt">pode vir também de: ' .. esc(table.concat(v.otherLemmas, ", ")) .. "</div>"
    end
    for _, e in ipairs(r.entries) do
        local head = "<b>" .. esc(e.stressed) .. "</b> <i>" .. esc(M.POS_PT[e.pos] or e.pos or "") .. "</i>"
        if e.ipa then head = head .. ' <span class="ipa">' .. esc(e.ipa) .. "</span>" end
        local li = {}
        for _, s in ipairs(e.senses) do
            if s.pt then
                li[#li + 1] = "<li>" .. esc(s.pt) .. ' <span class="en">(' .. esc(s.en) .. ")</span></li>"
            else
                li[#li + 1] = '<li><span class="en">' .. esc(s.en) .. "</span></li>"
            end
        end
        h[#h + 1] = '<div class="entry">' .. head .. "<ol>" .. table.concat(li) .. "</ol></div>"
    end
    return table.concat(h, "\n")
end

--- Tem pelo menos uma letra cirílica (U+0400–U+04FF: bytes D0–D3).
function M.hasCyr(s) return s:find("[\208-\211][\128-\191]") ~= nil end

return M
