#!/bin/sh
# Teste de ponta a ponta da revisão num KOReader de verdade (Linux, sem janela): salva três palavras, abre a
# revisão, mostra a resposta, responde, desfaz e responde até a fila esvaziar; confere o bukvar.json.
#
#   spec/e2e-review.sh ~/koreader-teste/lib/koreader /caminho/bukvar-dict.sqlite [pasta de saída]
set -e
KO="$1"; DICT="$2"; OUT="${3:-/tmp/bukvar-e2e-review}"
[ -f "$KO/reader.lua" ] && [ -f "$DICT" ] || { sed -n 2,6p "$0"; exit 2; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
H="$OUT/home"
rm -rf "$OUT" && mkdir -p "$H/plugins" "$H/bukvar"
ln -s "$HERE" "$H/plugins/bukvar.koplugin"
cp -r "$HERE/spec/e2e/reviewtest.koplugin" "$H/plugins/"
ln -s "$(realpath "$DICT")" "$H/bukvar/bukvar-dict.sqlite"
cd "$KO"
for i in 1 2; do  # o primeiro início mostra um aviso sobre cores
  rm -f "$H/bukvar/bukvar.json"
  KO_HOME="$H" BUKVAR_TEST_OUT="$OUT" SDL_VIDEODRIVER=dummy EMULATE_READER_W=1236 EMULATE_READER_H=1648 \
    timeout 180 ./reader.lua "$HERE/spec/e2e/teste.html" > "$OUT/log$i.txt" 2>&1 || true
done
cat "$OUT/reviewtest.txt"
grep -q "^para agora: 3$" "$OUT/reviewtest.txt"
grep -q "^depois de desfazer: книга estado new$" "$OUT/reviewtest.txt"
grep -q "^verso de книга ipa \[ˈknʲiɡə\]$" "$OUT/reviewtest.txt"
grep -q "^para agora no fim: 0$" "$OUT/reviewtest.txt"
grep -q "^frase frente: sentence Она́ сказа́ла, что ещё не ви́дела Москвы́.$" "$OUT/reviewtest.txt"
grep -q "^frase IPA: \[ɐˈna skɐˈzaɫə ˈʂto (j)ɪˈɕːɵ nʲe ˈvʲidʲɪɫə mɐskˈvɨ\]$" "$OUT/reviewtest.txt"
echo "ok: revisão completa (prints em $OUT)"
