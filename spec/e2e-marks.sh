#!/bin/sh
# Teste de ponta a ponta do sublinhado das palavras do baralho num KOReader de verdade (Linux, sem janela), em
# spec/e2e/teste.html (CRE), spec/e2e/teste.pdf (MuPDF) e spec/e2e/teste-pagina.pdf com refluxo (text_wrap): palavras
# flexionadas casam com o lema, o traço segue o estado do cartão e fica sob a palavra certa na página refeita, uma
# palavra salva passa a ser sublinhada e o popup diz que a palavra está no baralho.
#
#   spec/e2e-marks.sh ~/koreader-teste/lib/koreader /caminho/bukvar-dict.sqlite [pasta de saída]
#
# Com o dicionário de antes do índice ix_fl, o teste também passa (pelo caminho sem índice).
set -e
KO="$1"; DICT="$2"; OUT="${3:-/tmp/bukvar-e2e-marks}"
[ -f "$KO/reader.lua" ] && [ -f "$DICT" ] || { sed -n 2,8p "$0"; exit 2; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
H="$OUT/home"
rm -rf "$OUT" && mkdir -p "$H/plugins" "$H/bukvar"
ln -s "$HERE" "$H/plugins/bukvar.koplugin"
cp -r "$HERE/spec/e2e/markstest.koplugin" "$H/plugins/"
ln -s "$(realpath "$DICT")" "$H/bukvar/bukvar-dict.sqlite"
# o KOReader guarda as opções de cada livro (refluxo inclusive) em .sdr ao lado dele: começa sem nenhum
rm -rf "$HERE"/spec/e2e/*.sdr
cd "$KO"
run() {  # run LIVRO [prep]
  rm -f "$H/bukvar/bukvar.json" "$OUT/markstest.txt"
  MARKSTEST_PREP="${2:-}" KO_HOME="$H" BUKVAR_TEST_OUT="$OUT" SDL_VIDEODRIVER=dummy EMULATE_READER_W=1236 EMULATE_READER_H=1648 \
    timeout 120 ./reader.lua "$1" > "$OUT/log-$(basename "$1").txt" 2>&1 || true
}
run "$HERE/spec/e2e/teste.html"  # o primeiro início mostra um aviso sobre cores
run "$HERE/spec/e2e/teste.html"; cp "$OUT/markstest.txt" "$OUT/html.txt"
run "$HERE/spec/e2e/teste.pdf"; cp "$OUT/markstest.txt" "$OUT/pdf.txt"
# PDF com refluxo (text_wrap), como no Kindle: o refluxo é ligado pelo menu, o livro fecha e abre de novo já com ele.
# Uma página A4 cheia vira várias telas, e cada traço visível tem de estar sob a mesma palavra.
LIVRO="$HERE/spec/e2e/teste-pagina.pdf"
rm -rf "${LIVRO%.pdf}.sdr"
run "$LIVRO" prep
run "$LIVRO"; cp "$OUT/markstest.txt" "$OUT/pdf-refluxo.txt"
rm -rf "$HERE"/spec/e2e/*.sdr
cat "$OUT/html.txt" "$OUT/pdf.txt" "$OUT/pdf-refluxo.txt"
grep -q "^html inicio: замке=young книги=learning сказала=mature$" "$OUT/html.txt"
grep -q "^html depois: .*Москвы.*=learning" "$OUT/html.txt"
grep -q "^popup: No seu baralho: aprendendo · volta hoje$" "$OUT/html.txt"
grep -q "^pdf inicio: замке.=young книги=learning сказала,=mature$" "$OUT/pdf.txt"
grep -q "^pdf depois: .*Москвы.=learning" "$OUT/pdf.txt"
# no refluxo cada traço visível tem de estar sob a mesma palavra (o teste conta as que não estão)
grep -Eq "^pdf-refluxo inicio: [1-9][0-9]* na tela, 0 erradas" "$OUT/pdf-refluxo.txt"
grep -Eq "^pdf-refluxo depois: [1-9][0-9]* na tela, 0 erradas" "$OUT/pdf-refluxo.txt"
echo "ok: sublinhado no HTML, no PDF e no PDF com refluxo, palavra nova entra, popup com o estado (prints em $OUT)"
