--[[--
O `bukvar.json` no aparelho: ler, salvar palavras (flashcards), apagar, gravar. Mesmo formato do app
(docs/DADOS.md do repositório bukvar) e as mesmas regras de `saveWord`/`deleteWord` do `src/store.ts`.

Funções puras sobre a tabela de dados; ler e gravar o arquivo recebem as funções de JSON (no KOReader, o
rapidjson). Sem dependências do KOReader.

@module bukvar_store
]]

local Merge = require("bukvar_merge")
local Srs = require("bukvar_srs")
local Dict = require("bukvar_dict")

local M = {}

-- ------------------------------------------------------------------ ids
local function randomBytes(n)
    local f = io.open("/dev/urandom", "rb")
    if f then
        local b = f:read(n)
        f:close()
        if b and #b == n then return b end
    end
    local t = {}
    for i = 1, n do t[i] = string.char(math.random(0, 255)) end
    return table.concat(t)
end

--- 12 caracteres hexadecimais aleatórios, como o `uid()` do app.
function M.uid()
    return (randomBytes(6):gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

-- --------------------------------------------------------------- dados
function M.emptyData()
    return Merge.emptyData()
end

--- Completa o que faltar num arquivo lido (tabelas ausentes, settings).
function M.normalize(d)
    if type(d) ~= "table" then return M.emptyData() end
    d.v = d.v or 1
    d.app = "bukvar"
    d.updatedAt = d.updatedAt or 0
    for _, t in ipairs(Merge.TABLES) do
        if type(d[t]) ~= "table" then d[t] = {} end
    end
    if type(d.settings) ~= "table" then d.settings = { newLimit = 20, retention = 0.9, updated = 0 } end
    return d
end

--- Troca o `null` do decodificador (o rapidjson usa um sentinela) por nil, em toda a árvore.
function M.stripNull(v, null)
    if type(v) ~= "table" then
        if null ~= nil and v == null then return nil end
        return v
    end
    for k, x in pairs(v) do v[k] = M.stripNull(x, null) end
    return v
end

-- ----------------------------------------------------------- palavras
--- Sua tradução de uma palavra (pelo lema) ou de uma frase, se houver (getMine do app).
function M.getMine(d, kind, text)
    local k = kind == "word" and Dict.key(text) or M.normSentence(text)
    local m = d.mine[kind .. ":" .. k]
    if m and not m.deleted then return m.text end
    return nil
end

--- Chave de uma frase: a mesma de text.ts (normSentence).
function M.normSentence(s)
    return (Dict.key(s):gsub("%s+", " "))
end

--[[--
Salva uma palavra como flashcard. `w`: lemma, form, stressed, meaning, sentence, sentencePt, bookId, page.
Não duplica a mesma palavra do mesmo livro (como o app). Devolve o id e se já existia.
]]
function M.saveWord(d, w, now, uid)
    for id, x in pairs(d.words) do
        if not x.deleted and x.lemma == w.lemma and (x.bookId or false) == (w.bookId or false) then
            return id, true
        end
    end
    local id = (uid or M.uid)()
    d.words[id] = {
        id = id,
        lemma = w.lemma,
        form = w.form or "",
        stressed = w.stressed,
        meaning = w.meaning,
        sentence = w.sentence,
        sentencePt = w.sentencePt,
        bookId = w.bookId,
        page = w.page,
        created = now,
        srs = Srs.newSrs(),
        aiReviewed = false,
        updated = now,
    }
    d.updatedAt = now
    return id, false
end

--- Apaga uma palavra e as respostas dela (lápides, para a exclusão chegar aos outros aparelhos), como o
--- deleteWords do app.
function M.deleteWord(d, id, now)
    local w = d.words[id]
    if not w then return false end
    w.deleted, w.updated = true, now
    for _, r in pairs(d.reviews) do
        if r.wordId == id and not r.deleted then r.deleted, r.updated = true, now end
    end
    d.updatedAt = now
    return true
end

--- Palavras vivas, as mais recentes primeiro.
--[[--
Salva uma frase como flashcard (kind = "sentence": a frente é a frase; o verso, a tradução). A frase é também o
lemma, a chave para não duplicar a mesma frase do mesmo livro. `pt`: a tradução, se já houver (sem ela, o app do
celular traduz quando sincronizar). Devolve o id e se já existia.
]]
function M.cleanSentence(s)
    return Dict.trim((s or ""):gsub("%s+", " "))
end

function M.saveSentence(d, sentence, pt, page, bookId, now, uid)
    local text = M.cleanSentence(sentence)
    for id, x in pairs(d.words) do
        if not x.deleted and x.kind == "sentence" and x.lemma == text and (x.bookId or false) == (bookId or false) then
            return id, true
        end
    end
    local id = (uid or M.uid)()
    d.words[id] = {
        id = id,
        kind = "sentence",
        lemma = text,
        form = "",
        sentence = text,
        sentencePt = (pt and pt ~= "") and pt or nil,
        bookId = bookId,
        page = page,
        created = now,
        srs = Srs.newSrs(),
        aiReviewed = false,
        updated = now,
    }
    d.updatedAt = now
    return id, false
end

function M.liveWords(d)
    local out = {}
    for _, w in pairs(d.words) do
        if not w.deleted then out[#out + 1] = w end
    end
    table.sort(out, function(a, b) return (a.created or 0) > (b.created or 0) end)
    return out
end

--- O flashcard a salvar a partir de uma busca (bukvar_dict.lookup), como o onSave do painel do app.
function M.wordFromLookup(d, word, r, sentence, page, bookId)
    local v = Dict.view(word, r)
    local stressed = v.mainEntry and v.mainEntry.stressed or r.stressed
    return {
        lemma = v.mainLemma,
        form = word,
        stressed = stressed,
        meaning = M.getMine(d, "word", v.mainLemma) or v.meaning,
        sentence = sentence,
        sentencePt = sentence and M.getMine(d, "sentence", sentence) or nil,
        bookId = bookId,
        page = page,
    }
end

-- ---------------------------------------------------------------- frase
-- Fim de frase: . ! ? … seguido de espaço e maiúscula (ou fim do texto), mas não depois de abreviações comuns
-- (рис., т. е., см., г., и др.). Mesma regra de src/lib/pdfText.ts (sentenceAround).
local ABBR = { "рис", "т", "е", "см", "г", "гг", "др", "пр", "стр", "с", "им", "ст", "табл", "т.е", "т.к", "т.д", "т.п" }

local function isEndAt(t, i)
    -- t: texto; i: posição (byte) de um caractere final; devolve true se aí termina a frase
    local c = t:sub(i, i)
    local ellipsis = t:sub(i, i + 2) == "…"
    if not (c == "." or c == "!" or c == "?" or ellipsis) then return false end
    if c == "." then
        local before = Dict.lower(t:sub(math.max(1, i - 16), i - 1))
        for _, a in ipairs(ABBR) do
            local s = before:sub(-#a)
            local pre = before:sub(-#a - 1, -#a - 1)
            if s == a and (pre == "" or pre:match("[%s(]")) then return false end
        end
    end
    local j = i + (ellipsis and 3 or 1)
    while j <= #t and t:sub(j, j):match("[%s)\"]") or t:sub(j, j + 1) == "»" do
        j = j + (t:sub(j, j + 1) == "»" and 2 or 1)
    end
    if j > #t then return true end
    local b1, b2 = t:byte(j), t:byte(j + 1)
    if t:sub(j, j):match("[A-Z0-9\"%-]") then return true end
    if b1 == 0xD0 and b2 and b2 >= 0x80 and b2 <= 0xAF then return true end -- maiúscula cirílica
    if t:sub(j, j + 1) == "«" or t:sub(j, j + 2) == "—" or t:sub(j, j + 2) == "–" then return true end
    return false
end

--- A frase em volta da palavra: `before` e `after` são os trechos do texto antes e depois dela.
function M.sentenceAround(before, word, after)
    -- o KOReader devolve o contexto com espaços nas pontas; a pontuação colada à palavra vem no `after`
    before = (before or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    after = (after or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    local glued = after:match("^[,.;:!?)%]]") or after:sub(1, 2) == "»" or after:sub(1, 3) == "…"
    local t = before .. (before ~= "" and " " or "") .. word .. ((after ~= "" and not glued) and " " or "") .. after
    local l = #before + (before ~= "" and 2 or 1)
    local r = l + #word - 1
    local s, e = 1, #t
    for i = l - 1, 1, -1 do
        if isEndAt(t, i) then
            s = i + (t:sub(i, i + 2) == "…" and 3 or 1)
            break
        end
    end
    for i = r + 1, #t do
        if isEndAt(t, i) then
            e = i + (t:sub(i, i + 2) == "…" and 2 or 0)
            break
        end
    end
    return (t:sub(s, e):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- ------------------------------------------------------------ arquivo
--- Marca toda tabela como objeto JSON (o bukvar.json só tem objetos: `{}` vazio não pode virar `[]`).
function M.asObjects(v, object)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = M.asObjects(x, object) end
    return object and object(t) or t
end

--- Lê o arquivo. `codec`: { decode = function(texto) -> tabela, null = sentinela ou nil }.
--- Arquivo ausente: dados vazios. Arquivo estragado: nil e o erro (nunca sobrescrever um arquivo que não se leu).
function M.load(path, codec)
    local f = io.open(path, "rb")
    if not f then return M.emptyData() end
    local s = f:read("*a")
    f:close()
    if not s or s:match("^%s*$") then return M.emptyData() end
    local ok, d = pcall(codec.decode, s)
    if not ok or type(d) ~= "table" then return nil, "bukvar.json não é um JSON válido" end
    if d.app and d.app ~= "bukvar" then return nil, "bukvar.json não é do Bukvar" end
    return M.normalize(M.stripNull(d, codec.null))
end

--- Grava com segurança: escreve ao lado e troca no fim. `codec`: { encode = function(tabela) -> texto, object = ... }.
function M.save(path, d, codec)
    local tmp = path .. ".tmp"
    local text, err = codec.encode(M.asObjects(d, codec.object))
    if not text then return false, err end
    local f, ferr = io.open(tmp, "wb")
    if not f then return false, ferr end
    f:write(text)
    f:close()
    local ok, rerr = os.rename(tmp, path)
    if not ok then
        os.remove(tmp)
        return false, rerr
    end
    return true
end

--- Lê, aplica `change(d)` e grava (se o arquivo atual se leu). Devolve o resultado de `change`.
function M.update(path, codec, change)
    local d, err = M.load(path, codec)
    if not d then return nil, err end
    local res = { change(d) }
    local ok, serr = M.save(path, d, codec)
    if not ok then return nil, serr end
    return (table.unpack or unpack)(res, 1, 2)
end

return M
