#!/bin/sh
# Teste de ponta a ponta de "★ Salvar no Bukvar" num KOReader de verdade (Linux, sem janela): toque longo em
# palavras de spec/e2e/teste.html, aperta o botão e confere o bukvar.json (formato, duplicata, frase, página).
#
#   spec/e2e-save.sh ~/koreader-teste/lib/koreader /caminho/bukvar-dict.sqlite [pasta de saída]
set -e
KO="$1"; DICT="$2"; OUT="${3:-/tmp/bukvar-e2e-save}"
[ -f "$KO/reader.lua" ] && [ -f "$DICT" ] || { sed -n 2,6p "$0"; exit 2; }
HERE="$(cd "$(dirname "$0")/.." && pwd)"
H="$OUT/home"
rm -rf "$OUT" && mkdir -p "$H/plugins" "$H/bukvar"
ln -s "$HERE" "$H/plugins/bukvar.koplugin"
cp -r "$HERE/spec/e2e/savetest.koplugin" "$H/plugins/"
ln -s "$(realpath "$DICT")" "$H/bukvar/bukvar-dict.sqlite"
cd "$KO"
# o primeiro início mostra um aviso sobre cores: um início antes, que também roda o teste
for i in 1 2; do
  rm -f "$H/bukvar/bukvar.json"
  KO_HOME="$H" BUKVAR_TEST_OUT="$OUT" SDL_VIDEODRIVER=dummy EMULATE_READER_W=1236 EMULATE_READER_H=1648 \
    timeout 120 ./reader.lua "$HERE/spec/e2e/teste.html" > "$OUT/log$i.txt" 2>&1 || true
done
cat "$OUT/savetest.txt"
grep -q "^palavra: книга | кни́га | livro | Мы стали читать книги о старом замке. | página 1$" "$OUT/savetest.txt"
# fim do texto de teste: o contexto do KOReader acaba sem o ponto final
grep -q "^palavra: сказать | сказа́ть | dizer | Она сказала, что ещё не видела Москвы.\{0,1\} | página 1$" "$OUT/savetest.txt"
grep -q "^1-книги botão depois: ★ Salva no Bukvar$" "$OUT/savetest.txt"
grep -q "^2-книги-de-novo popup: Bukvar botão: não há$" "$OUT/savetest.txt"
grep -q "^botão de frase: ★ Frase no Bukvar$" "$OUT/savetest.txt"
grep -q "^frase: Мы стали читать книги о старом замке. | tradução .* | página 1$" "$OUT/savetest.txt"
grep -q "^contagem no menu: 3$" "$OUT/savetest.txt"
echo "ok: palavras salvas com frase e página, sem duplicata (prints em $OUT)"
