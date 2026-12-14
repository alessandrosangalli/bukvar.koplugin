#!/bin/sh
# Teste de ponta a ponta da sincronização com o Google Drive num KOReader de verdade (Linux, sem janela), contra um
# Google falso local (spec/fake_google.py): login por código, envio, recebimento e respostas da revisão.
#
#   spec/e2e-drive.sh ~/koreader-teste/lib/koreader /caminho/bukvar-dict.sqlite [pasta de saída]
set -e
KO="$1"; DICT="$2"; OUT="${3:-/tmp/bukvar-e2e-drive}"
[ -f "$KO/reader.lua" ] && [ -f "$DICT" ] || { sed -n 2,6p "$0"; exit 2; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
H="$OUT/home"
PORT=18765
rm -rf "$OUT" && mkdir -p "$H/plugins" "$H/bukvar"
ln -s "$HERE" "$H/plugins/bukvar.koplugin"
cp -r "$HERE/spec/e2e/drivetest.koplugin" "$H/plugins/"
ln -s "$(realpath "$DICT")" "$H/bukvar/bukvar-dict.sqlite"
echo '{"installed":{"client_id":"cid","client_secret":"sec"}}' > "$H/bukvar/google.json"
cd "$KO"
for i in 1 2; do  # o primeiro início mostra um aviso sobre cores
  rm -f "$H/bukvar/bukvar.json" "$H/bukvar/drive.json"
  python3 "$HERE/spec/fake_google.py" $PORT & SERVER=$!
  sleep 1
  KO_HOME="$H" BUKVAR_TEST_OUT="$OUT" BUKVAR_FAKE_GOOGLE="http://127.0.0.1:$PORT" SDL_VIDEODRIVER=dummy \
    EMULATE_READER_W=1236 EMULATE_READER_H=1648 \
    timeout 180 ./reader.lua "$HERE/spec/e2e/teste.html" > "$OUT/log$i.txt" 2>&1 || true
  kill $SERVER 2>/dev/null || true
  wait $SERVER 2>/dev/null || true
done
cat "$OUT/drivetest.txt"
grep -q "^conectado depois: true$" "$OUT/drivetest.txt"
grep -q "^pendente depois de salvar: true$" "$OUT/drivetest.txt"
grep -q "^palavra do Kindle no Drive: книга$" "$OUT/drivetest.txt"
grep -q "^pendente depois de sincronizar: nil$" "$OUT/drivetest.txt"
grep -q "^ao dormir, enviou: замок$" "$OUT/drivetest.txt"
grep -q "^palavra do celular no Kindle: дом$" "$OUT/drivetest.txt"
grep -q "^respostas no Drive: 1$" "$OUT/drivetest.txt"
echo "ok: sincronização com o Drive (prints em $OUT)"
