# bukvar.koplugin

Plugin do [KOReader](https://github.com/koreader/koreader) para o [Bukvar](https://github.com/alessandrosangalli/bukvar),
o leitor de russo: tônica, gramática e significado ao tocar numa palavra, palavras salvas como flashcards (FSRS-6) e
revisão no próprio e-reader (Kindle com jailbreak, Kobo, PocketBook, Android), usando o mesmo `bukvar.json` do app.

> **Estado: em construção.** Prontos e testados: o agendador FSRS-6 (`bukvar_srs.lua`) e a mescla do
> `bukvar.json` (`bukvar_merge.lua`), idênticos ao app. O `main.lua` ainda é um esqueleto (menu *Bukvar → Sobre*) e
> não foi testado num KOReader.

## Já dá para usar: o dicionário

Sem plugin nenhum, o KOReader já pode usar o dicionário do Bukvar em formato StarDict: ao tocar numa forma
flexionada (`книги`) aparecem a tônica (`кни́ги`), a gramática em português e o verbete do lema (`кни́га — livro`).
A busca aceita texto com acento tônico e com `ё`. Ele é gerado no repositório do app por
[`tools/build_stardict.py`](https://github.com/alessandrosangalli/bukvar/blob/main/tools/build_stardict.py);
descompacte `bukvar-ru-pt.zip` em `koreader/data/dict/` (no Kindle, `/mnt/us/koreader/data/dict/`) e reinicie o KOReader.

## Instalar o plugin

Baixe `bukvar.koplugin.zip` do [Release mais recente](https://github.com/alessandrosangalli/bukvar.koplugin/releases)
e descompacte em `koreader/plugins/` (no Kindle, `/mnt/us/koreader/plugins/bukvar.koplugin/`). Ou clone direto:

```sh
git clone https://github.com/alessandrosangalli/bukvar.koplugin.git koreader/plugins/bukvar.koplugin
```

Os dados ficam em `koreader/bukvar/`: `bukvar-dict.sqlite` (o dicionário completo, do Release `dicionario-v1` do app)
e `bukvar.json` (palavras e flashcards, no [formato do app](https://github.com/alessandrosangalli/bukvar/blob/main/docs/DADOS.md)).

## Plano

O estudo completo (API de plugins, limitações do Kindle, lematização, tradução, sincronização com o Drive) está em
[`docs/KOREADER.md`](https://github.com/alessandrosangalli/bukvar/blob/main/docs/KOREADER.md) no repositório do app.
Em resumo:

1. **Consulta**: abrir `bukvar-dict.sqlite` (`lua-ljsqlite3`, já vem no KOReader), dar ao KOReader os lemas da palavra
   tocada (suporte a idioma, como o `japanese.koplugin`) e mostrar tônica, gramática e sentidos no popup do dicionário.
2. **Salvar palavras** com a frase em volta no `bukvar.json` (botão no popup e no menu de destaque).
3. **Revisar** os flashcards no e-reader, com o agendador daqui.
4. **Sincronizar** com o Google Drive pelo fluxo de login de dispositivos (código digitado no celular), usando a mesma
   mescla registro a registro do app.

## Testes

O agendador e a mescla são Lua puro e rodam fora do KOReader. Os testes comparam com o app:

- `spec/fsrs_ref.json`: os casos do py-fsrs que o app também usa (`src/lib/__fixtures__/fsrs_ref.json`);
- `spec/ref_<fuso>.json`: ~800 respostas geradas do `srs.ts` do app (estado, datas, intervalos, memória, prévias
  dos botões), em São Paulo e em Berlim (horário de verão);
- os casos do `merge.test.ts` do app.

```sh
spec/run.sh   # usa luajit ou lua; sem eles, o LuaJIT do pacote Python lupa (via uv)
```

Quando o agendador do app mudar, regenere os casos no repositório do app (comando no topo de
[`tools/gen_koreader_ref.mjs`](https://github.com/alessandrosangalli/bukvar/blob/main/tools/gen_koreader_ref.mjs))
e copie para `spec/`.

## Lançar uma versão

Crie uma tag `vX.Y.Z` e envie (`git push --tags`): o workflow `release.yml` roda os testes e publica
`bukvar.koplugin.zip` (só os arquivos do plugin, sem `spec/`).

## Licença

[AGPL-3.0-or-later](LICENSE), a mesma do KOReader, que carrega o plugin no próprio processo.
Copyright (C) 2026 Alessandro Sangalli.
