#!/bin/sh
# Teste de ponta a ponta num KOReader de verdade (Linux), sem abrir janela: um plugin de teste toca em palavras
# russas de spec/e2e/teste.html pelo caminho normal do dicionário e grava os resultados e um print de cada popup.
#
#   spec/e2e.sh ~/koreader-teste/lib/koreader /caminho/para/bukvar-dict.sqlite [pasta de saída]
#
# O primeiro argumento é a pasta do KOReader para Linux (do koreader-linux-x86_64-*.tar.xz, onde fica reader.lua).
set -e
KO="$1"; DICT="$2"; OUT="${3:-/tmp/bukvar-e2e}"
[ -f "$KO/reader.lua" ] && [ -f "$DICT" ] || { sed -n 2,7p "$0"; exit 2; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
HOME_DIR="$OUT/home"
rm -rf "$OUT" && mkdir -p "$HOME_DIR/plugins" "$HOME_DIR/bukvar"
ln -s "$HERE" "$HOME_DIR/plugins/bukvar.koplugin"
cp -r "$HERE/spec/e2e/bukvartest.koplugin" "$HOME_DIR/plugins/"
ln -s "$(realpath "$DICT")" "$HOME_DIR/bukvar/bukvar-dict.sqlite"
# o primeiro início mostra um aviso sobre cores que cobriria o popup: um início sem livro antes
cd "$KO"
KO_HOME="$HOME_DIR" BUKVAR_TEST_OUT="$OUT" SDL_VIDEODRIVER=dummy EMULATE_READER_W=1236 EMULATE_READER_H=1648 \
  timeout 120 ./reader.lua "$HERE/spec/e2e/teste.html" > "$OUT/log1.txt" 2>&1 || true
KO_HOME="$HOME_DIR" BUKVAR_TEST_OUT="$OUT" SDL_VIDEODRIVER=dummy EMULATE_READER_W=1236 EMULATE_READER_H=1648 \
  timeout 120 ./reader.lua "$HERE/spec/e2e/teste.html" > "$OUT/log.txt" 2>&1
cat "$OUT/results.txt"
n=$(grep -c "popup: dict=Bukvar is_html=true" "$OUT/results.txt" || true)
echo "popups do Bukvar: $n de 6 (prints em $OUT)"
[ "$n" -eq 6 ]
