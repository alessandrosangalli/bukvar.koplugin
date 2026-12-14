#!/bin/sh
# Teste de ponta a ponta do atualizador, num KOReader de verdade (Linux, sem janela) e com a internet:
# instala o plugin desta pasta fingindo ser a versão 0.0.1, sem dicionário, e aceita os diálogos. Espera que ele
# se atualize para o Release mais recente do GitHub e baixe o dicionário (44 MB).
#
#   spec/e2e-update.sh ~/koreader-teste/lib/koreader [pasta de saída]
set -e
KO="$1"; OUT="${2:-/tmp/bukvar-e2e-update}"
[ -f "$KO/reader.lua" ] || { sed -n 2,7p "$0"; exit 2; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
H="$OUT/home"; P="$H/plugins/bukvar.koplugin"
rm -rf "$OUT" && mkdir -p "$P"
cp "$HERE"/*.lua "$HERE/README.md" "$HERE/LICENSE" "$P/"
sed -i 's/version = "dev"/version = "0.0.1"/' "$P/_meta.lua"
cp -r "$HERE/spec/e2e/updtest.koplugin" "$H/plugins/"
cd "$KO"
KO_HOME="$H" BUKVAR_TEST_OUT="$OUT" SDL_VIDEODRIVER=dummy timeout 900 ./reader.lua "$HERE/spec/e2e/teste.html" > "$OUT/log.txt" 2>&1
cat "$OUT/updtest.txt"
grep -q "^versão no disco depois: 0.0.1$" "$OUT/updtest.txt" && { echo "FALHA: não atualizou"; exit 1; }
grep -q "^dicionário depois: 2$" "$OUT/updtest.txt" || { echo "FALHA: dicionário"; exit 1; }
grep -q "^busca сказала: \[" "$OUT/updtest.txt" || { echo "FALHA: busca"; exit 1; }
echo "ok: atualizou, baixou o dicionário e a busca funciona"
