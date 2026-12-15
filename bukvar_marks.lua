--[[--
Palavras do baralho sublinhadas na página: as regras, sem nada do KOReader (testadas em spec/run.lua).

- `category(w)`: que traço o cartão ganha (aprendendo, em revisão ou já aprendido).
- `deckIndex(words)`: lema → cartão que manda no traço (o mais "atrasado", quando há dois com o mesmo lema).
- `Matcher`: forma da página → lema do baralho. Com o índice `ix_fl` no dicionário (a partir do Release que o
  traz), carrega de uma vez todas as formas dos lemas do baralho e a página vira só consulta a tabela Lua; sem ele,
  pergunta o lema de cada palavra nova ao SQLite e guarda a resposta.
- `core(s)`: a parte cirílica de uma palavra do PDF (que vem com a pontuação grudada).
- `status(w, now)`: a linha "No seu baralho" do popup.

@module bukvar_marks
]]

local Dict = require("bukvar_dict")

local M = {}

--- Intervalo (dias) a partir do qual o cartão conta como aprendido e deixa de ser sublinhado.
M.MATURE_DAYS = 21

local RANK = { learning = 3, young = 2, mature = 1 }
M.RANK = RANK

--- "learning" (nova, aprendendo, reaprendendo), "young" (em revisão) ou "mature" (intervalo ≥ 21 dias).
function M.category(w)
    local s = type(w.srs) == "table" and w.srs or {}
    if s.state == "review" then
        return (tonumber(s.ivl) or 0) >= M.MATURE_DAYS and "mature" or "young"
    end
    return "learning"
end

--- Palavras do baralho (sem as apagadas e sem os cartões de frase): lema (chave) → { cat, word }.
function M.deckIndex(words)
    local out = {}
    for _, w in pairs(words or {}) do
        if type(w) == "table" and not w.deleted and w.kind ~= "sentence" and type(w.lemma) == "string" then
            local k = Dict.key(w.lemma)
            if k ~= "" then
                local cat = M.category(w)
                local cur = out[k]
                if not cur or RANK[cat] > RANK[cur.cat] then out[k] = { cat = cat, word = w } end
            end
        end
    end
    return out
end

local function isLead(b) return b and b >= 208 and b <= 211 end
local function isCont(b) return b and b >= 128 and b <= 191 end

--- Do primeiro ao último caractere cirílico (o hífen do meio fica: "каким-то"); nil se não houver cirílico.
function M.core(s)
    if type(s) ~= "string" then return nil end
    local a = s:find("[\208-\211][\128-\191]")
    if not a then return nil end
    for i = #s - 1, a, -1 do
        if isLead(s:byte(i)) and isCont(s:byte(i + 1)) then return s:sub(a, i + 1) end
    end
    return nil
end

-- ------------------------------------------------------------- forma → lema
local Matcher = {}
Matcher.__index = Matcher

local function rows(stmt, k)
    stmt:reset()
    stmt:clearbind()
    stmt:bind1(1, k)
    local out = {}
    while true do
        local row = stmt:step()
        if not row then break end
        out[#out + 1] = row[1]
    end
    return out
end

--- `conn`: a conexão lua-ljsqlite3 do dicionário (pode ser nil: aí só casa o próprio lema).
function M.newMatcher(conn)
    local self = setmetatable({ conn = conn, deck = {}, form = {}, owners = {} }, Matcher)
    if conn then
        local ok, st = pcall(conn.prepare, conn, "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = 'ix_fl'")
        local has = ok and st and st:step() ~= nil
        if ok and st then pcall(st.close, st) end
        if has then
            self.qForms = conn:prepare("SELECT key FROM forms WHERE lemma_key = ?")
        else
            self.qLemma = conn:prepare("SELECT lemma_key FROM forms WHERE key = ?")
        end
    end
    -- com o índice, `form` tem todas as formas do baralho e o que não está lá não é do baralho
    self.complete = self.qForms ~= nil or conn == nil
    return self
end

-- quando uma forma é de dois lemas do baralho (стали: стать e сталь), fica o de traço mais forte
function Matcher:better(a, b)
    local da, db = self.deck[a], self.deck[b]
    if not da then return b end
    if not db then return a end
    return RANK[db.cat] > RANK[da.cat] and b or a
end

function Matcher:addLemma(lemma)
    local forms = { lemma }
    for _, k in ipairs(rows(self.qForms, lemma)) do
        if type(k) == "string" and k ~= lemma then forms[#forms + 1] = k end
    end
    self.owners[lemma] = forms
    for _, k in ipairs(forms) do
        local cur = self.form[k]
        self.form[k] = cur and self:better(cur, lemma) or lemma
    end
end

function Matcher:removeLemma(lemma)
    for _, k in ipairs(self.owners[lemma] or {}) do
        if self.form[k] == lemma then
            self.form[k] = nil
            -- a forma pode ser de outro lema do baralho: procura de novo
            for other, forms in pairs(self.owners) do
                if other ~= lemma then
                    for _, f in ipairs(forms) do
                        if f == k then self.form[k] = self.form[k] and self:better(self.form[k], other) or other end
                    end
                end
            end
        end
    end
    self.owners[lemma] = nil
end

--- Troca o baralho (de deckIndex), carregando só as formas dos lemas novos.
function Matcher:setDeck(deck)
    local old = self.deck
    self.deck = deck
    if self.qForms then
        for lemma in pairs(old) do
            if not deck[lemma] then self:removeLemma(lemma) end
        end
        for lemma in pairs(deck) do
            if not old[lemma] then self:addLemma(lemma) end
        end
    elseif self.complete then
        self.form = {}
        for lemma in pairs(deck) do self.form[lemma] = lemma end
    else
        self.form = {} -- sem índice: as respostas guardadas valiam para o baralho antigo
    end
end

--- Lema do baralho para uma forma já em chave (Dict.key), ou nil.
function Matcher:lemmaOf(k)
    local v = self.form[k]
    if v ~= nil then return v or nil end
    if self.complete then return nil end
    local hit = self.deck[k] and k or false
    for _, l in ipairs(rows(self.qLemma, k)) do
        if l == nil or l == "" then l = k end
        if self.deck[l] then hit = hit and self:better(hit, l) or l end
    end
    self.form[k] = hit
    return hit or nil
end

--- Entrada do baralho (`{ cat, word }`) para uma palavra como aparece no texto, ou nil.
function Matcher:match(text)
    local c = M.core(text)
    if not c then return nil end
    local lemma = self:lemmaOf(Dict.key(c))
    return lemma and self.deck[lemma], lemma
end

-- ------------------------------------------------------------ popup
local DAY = 86400000
local CAT_PT = { learning = "aprendendo", young = "em revisão", mature = "aprendida" }

--- "No seu baralho: aprendendo · volta em 3 dias", para o popup do dicionário.
function M.status(w, now)
    local s = type(w.srs) == "table" and w.srs or {}
    if not s.state or s.state == "new" then return "No seu baralho: nova, ainda não revisada" end
    local cat = CAT_PT[M.category(w)]
    local due = tonumber(s.due)
    if not due then return "No seu baralho: " .. cat end
    local days = math.ceil((due - now) / DAY)
    local when
    if due <= now then when = "para revisar agora"
    elseif days <= 1 and os.date("%Y%m%d", math.floor(due / 1000)) == os.date("%Y%m%d", math.floor(now / 1000)) then
        when = "volta hoje"
    elseif days <= 1 then when = "volta amanhã"
    else when = ("volta em %d dias"):format(days) end
    return "No seu baralho: " .. cat .. " · " .. when
end

return M
