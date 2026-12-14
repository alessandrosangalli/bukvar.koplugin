--[[--
Lógica pura do atualizador do Bukvar (sem KOReader): versões, escolha do arquivo no Release, caminhos do zip.
A parte que baixa, extrai e reinicia fica em main.lua.

@module bukvar_update
]]

local M = {}

M.REPO = "alessandrosangalli/bukvar.koplugin"
--- Página que redireciona para a tag da versão mais nova. Não usa a API do GitHub, que sem login aceita só
--- 60 pedidos por hora por rede (num Wi-Fi compartilhado, o limite acaba fácil).
M.LATEST_PAGE = "https://github.com/" .. M.REPO .. "/releases/latest"
M.ASSET = "bukvar.koplugin.zip"
--- O dicionário que esta versão do plugin espera (meta.version do SQLite) e onde baixá-lo.
M.DICT_VERSION = 2
M.DICT_URL = "https://github.com/alessandrosangalli/bukvar/releases/download/dicionario-v2/bukvar-dict.zip"
--- Intervalo mínimo entre checagens automáticas.
M.CHECK_EVERY = 24 * 3600

--- "v1.2.3" / "1.2" → {1, 2, 3}; nil se não for uma versão.
function M.parseVersion(s)
    if type(s) ~= "string" then return nil end
    local body = s:match("^v?(%d+[%.%d]*)$")
    if not body then return nil end
    local out = {}
    for n in body:gmatch("%d+") do out[#out + 1] = tonumber(n) end
    return out
end

--- A versão `remote` é mais nova que `current`? Versões que não se leem (ex.: "dev") nunca são atualizadas.
function M.isNewer(remote, current)
    local a, b = M.parseVersion(remote), M.parseVersion(current)
    if not a or not b then return false end
    for i = 1, math.max(#a, #b) do
        local x, y = a[i] or 0, b[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

--- Instalação de desenvolvimento (cópia do git, versão "dev"): o atualizador não mexe nela.
function M.isDevInstall(version, hasGit)
    return hasGit or M.parseVersion(version) == nil
end

--- Do JSON de um Release do GitHub: versão (sem o "v") e URL do zip do plugin.
function M.fromRelease(rel)
    if type(rel) ~= "table" or type(rel.tag_name) ~= "string" then return nil end
    if rel.draft == true or rel.prerelease == true then return nil end
    local url
    for _, a in ipairs(rel.assets or {}) do
        if a.name == M.ASSET then url = a.browser_download_url end
    end
    if not url or not M.parseVersion(rel.tag_name) then return nil end
    return { version = rel.tag_name:gsub("^v", ""), url = url, notes = type(rel.body) == "string" and rel.body or "" }
end

--- Do endereço para onde /releases/latest redireciona (".../releases/tag/v0.2.0"): versão e URL do zip.
function M.fromLatestRedirect(location)
    if type(location) ~= "string" then return nil end
    local tag = location:match("/releases/tag/([^/?#]+)$")
    if not tag or not M.parseVersion(tag) then return nil end
    return {
        version = (tag:gsub("^v", "")),
        url = "https://github.com/" .. M.REPO .. "/releases/download/" .. tag .. "/" .. M.ASSET,
    }
end

--- Caminho de um arquivo do zip dentro da pasta do plugin, ou nil se não deve ser copiado.
--- O zip tem tudo sob "bukvar.koplugin/"; nada fora dela, nada com "..", nada absoluto.
function M.targetPath(entryPath)
    if type(entryPath) ~= "string" or entryPath:find("%.%.") or entryPath:sub(1, 1) == "/" then return nil end
    local rel = entryPath:match("^bukvar%.koplugin/(.+)$")
    if not rel or rel:sub(-1) == "/" then return nil end
    return rel
end

--- O zip extraído parece um plugin inteiro? (evita trocar o plugin por um download pela metade)
function M.looksComplete(files)
    local have = {}
    for _, f in ipairs(files) do have[f] = true end
    return have["main.lua"] and have["_meta.lua"] and have["bukvar_dict.lua"] and true or false
end

--- Hora de checar de novo? (`last` e `now` em segundos)
function M.due(last, now)
    return not last or now - last >= M.CHECK_EVERY or now < last
end

return M
