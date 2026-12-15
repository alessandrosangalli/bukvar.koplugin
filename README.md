# bukvar.koplugin

Plugin do [KOReader](https://github.com/koreader/koreader) para o [Bukvar](https://github.com/alessandrosangalli/bukvar),
o leitor de russo: tônica, gramática e significado ao tocar numa palavra, palavras salvas como flashcards (FSRS-6) e
revisão no próprio e-reader (Kindle com jailbreak, Kobo, PocketBook, Android), usando o mesmo `bukvar.json` do app.

> **Estado:** consulta, palavras salvas, revisão dos flashcards, palavras sublinhadas na página, sincronização com o Google Drive e atualização
> automática, testadas no KOReader 2026.07.1 do PC (o Drive, contra um Google falso); falta testar num Kindle.
>
> - Ao tocar numa palavra russa, o popup do dicionário mostra primeiro o Bukvar: a palavra com a tônica e a
>   pronúncia (IPA), a forma de dicionário, a gramática em português e os sentidos.
> - **★ Salvar no Bukvar** guarda a palavra como flashcard (lema, tônica, significado, a frase do livro e a página)
>   no `koreader/bukvar/bukvar.json`, no mesmo formato do app.
> - **★ Frase no Bukvar**, no menu de um trecho selecionado, guarda a frase como flashcard: na frente a frase com
>   a tônica de cada palavra; no verso a pronúncia (IPA) da frase e a tradução (com Wi-Fi, pelo tradutor do
>   KOReader; sem Wi-Fi, o app do celular traduz quando sincronizar).
> - **Bukvar → Revisar flashcards**: uma tela por cartão (a palavra e a frase; depois o significado), os quatro
>   botões com o tempo de cada um e *Desfazer*, com o mesmo agendador FSRS-6 do app. Dá para ligar a um gesto
>   (ação *Bukvar: revisar flashcards*).
> - **Bukvar → Google Drive**: entre uma vez com um código (abra google.com/device no celular e digite o código
>   que o Kindle mostra). Daí em diante o Kindle e o app usam o mesmo `bukvar.json` do Drive, mesclado registro a
>   registro: salve palavras lendo no Kindle e revise no celular (ou nos dois). Com o Wi-Fi ligado, sincroniza
>   sozinho logo depois de salvar uma palavra e ao abrir e fechar a revisão; o que ficou pendente (salvo sem Wi-Fi)
>   vai quando o Kindle dorme ou se fecha um livro com o Wi-Fi ligado. No menu, *Sincronizar agora*.
>   O app traduz no celular as frases das palavras que vieram do Kindle.
> - **Palavras do baralho sublinhadas na página**, em qualquer forma (`книгу` aparece marcada se `книга` está no
>   baralho), em EPUB, FB2, HTML e PDF: pontilhado para as novas e as que você está aprendendo, traço cinza para as
>   em revisão; as já aprendidas (intervalo de 21 dias ou mais) ficam sem traço. Ao tocar numa delas, o popup diz o
>   estado do cartão ("No seu baralho: em revisão · volta em 3 dias"). Liga e desliga em *Sublinhar palavras do
>   baralho*. Com o dicionário de antes do índice `ix_fl` também funciona, só que mais devagar nas primeiras páginas.

## Já dá para usar: o dicionário

Sem plugin nenhum, o KOReader já pode usar o dicionário do Bukvar em formato StarDict: ao tocar numa forma
flexionada (`книги`) aparecem a tônica (`кни́ги`), a gramática em português e o verbete do lema (`кни́га — livro`).
A busca aceita texto com acento tônico e com `ё`. Ele é gerado no repositório do app por
[`tools/build_stardict.py`](https://github.com/alessandrosangalli/bukvar/blob/main/tools/build_stardict.py);
descompacte `bukvar-ru-pt.zip` em `koreader/data/dict/` (no Kindle, `/mnt/us/koreader/data/dict/`) e reinicie o KOReader.

## Instalar o plugin

Só uma vez, à mão: baixe `bukvar.koplugin.zip` do
[Release mais recente](https://github.com/alessandrosangalli/bukvar.koplugin/releases/latest) e descompacte em
`koreader/plugins/` (no Kindle, fica `/mnt/us/koreader/plugins/bukvar.koplugin/`). Reinicie o KOReader.

**Daí em diante, ele se atualiza sozinho.** Uma vez por dia, se o Wi-Fi estiver ligado (o plugin nunca liga o Wi-Fi
por conta própria), ele procura uma versão nova aqui no GitHub e pergunta se pode atualizar; depois de atualizar,
oferece reiniciar o KOReader. Do mesmo jeito, se o dicionário faltar ou for de uma versão mais velha que a esperada,
ele oferece baixá-lo (44 MB, com barra de progresso; ocupa uns 220 MB em `koreader/bukvar/`). No primeiro uso, basta
aceitar o download do dicionário.

No menu *Ferramentas → Bukvar*:

- *Revisar flashcards (N para agora)* abre a revisão;
- *Palavras salvas (N)* lista as palavras (toque numa para ver a frase ou apagar);
- *Palavras novas por dia* (padrão 20, como no app);
- *Mostrar o Bukvar no dicionário* liga e desliga a consulta;
- *Sublinhar palavras do baralho* liga e desliga o sublinhado nas páginas;
- *Atualizações → Procurar atualização agora* (liga o Wi-Fi se precisar), *Procurar atualizações sozinho* (liga e
  desliga a checagem diária) e *Baixar o dicionário de novo*;
- *Sobre* diz onde está o dicionário.

Uma cópia do git (`git clone … koreader/plugins/bukvar.koplugin`) é tratada como instalação de desenvolvimento e
nunca é trocada pelo atualizador: atualize com `git pull`.

Sem Wi-Fi no aparelho, dá para instalar o dicionário à mão:
[`bukvar-dict.zip`](https://github.com/alessandrosangalli/bukvar/releases/download/dicionario-v2/bukvar-dict.zip),
descompactado em `koreader/bukvar/bukvar-dict.sqlite`.

As palavras salvas ficam em `koreader/bukvar/bukvar.json`, no
[formato do app](https://github.com/alessandrosangalli/bukvar/blob/main/docs/DADOS.md).

## Plano

O estudo completo (API de plugins, limitações do Kindle, lematização, tradução, sincronização com o Drive) está em
[`docs/KOREADER.md`](https://github.com/alessandrosangalli/bukvar/blob/main/docs/KOREADER.md) no repositório do app.
Em resumo:

1. **Consulta**: abrir `bukvar-dict.sqlite` (`lua-ljsqlite3`, já vem no KOReader), dar ao KOReader os lemas da palavra
   tocada (suporte a idioma, como o `japanese.koplugin`) e mostrar tônica, gramática e sentidos no popup do dicionário.
2. **Salvar palavras** com a frase em volta no `bukvar.json` (botão no popup e no menu de destaque).
3. **Revisar** os flashcards no e-reader, com o agendador daqui.
4. **Sincronizar** com o Google Drive pelo fluxo de login de dispositivos (código digitado no celular), usando a mesma
   mescla registro a registro do app. Feito: `bukvar_gdrive.lua`, `bukvar_sync.lua`, `bukvar_driveui.lua`.

## Testes

O agendador e a mescla são Lua puro e rodam fora do KOReader. Os testes comparam com o app:

- `spec/fsrs_ref.json`: os casos do py-fsrs que o app também usa (`src/lib/__fixtures__/fsrs_ref.json`);
- `spec/ref_<fuso>.json`: ~800 respostas geradas do `srs.ts` do app (estado, datas, intervalos, memória, prévias
  dos botões), em São Paulo e em Berlim (horário de verão);
- os casos do `merge.test.ts` do app;
- `spec/dict_ref.json`: 607 buscas feitas pelo `dict.ts` do app (formas, homógrafos, particípios, `ё`, acento,
  maiúsculas, hífen, palavras inexistentes), com o que o painel do app mostra, e `spec/mini-dict.sqlite` com só as
  linhas do dicionário que elas usam. A única diferença tolerada é de maiúsculas na tônica: o app mostra
  `москва́` (os pedaços JSON dele perdem a maiúscula), o plugin mostra `Москва́`.

```sh
spec/run.sh   # usa luajit ou lua; sem eles, o LuaJIT do pacote Python lupa (via uv)
```

**De ponta a ponta, num KOReader de verdade** (Linux, sem abrir janela): `spec/e2e.sh` instala o plugin num
KOReader temporário, toca em seis palavras russas de `spec/e2e/teste.html` pelo caminho normal do dicionário e grava
os resultados e um print de cada popup.

```sh
spec/e2e.sh ~/koreader-teste/lib/koreader ~/caminho/bukvar-dict.sqlite   # pasta do koreader-linux-x86_64-*.tar.xz
```

`spec/e2e-save.sh ~/koreader-teste/lib/koreader ~/caminho/bukvar-dict.sqlite` faz um toque longo de verdade em
palavras do texto, aperta *★ Salvar no Bukvar* e confere o `bukvar.json` (frase, página, sem duplicata). O arquivo que
os testes gravam (`spec/koreader_bukvar.json`) também é testado no app (`src/lib/koreader.test.ts`), pelo leitor de
dados e pela mescla do próprio app.

`spec/e2e-review.sh ~/koreader-teste/lib/koreader ~/caminho/bukvar-dict.sqlite` salva três palavras, abre a revisão,
mostra a resposta, responde, desfaz e responde até a fila esvaziar, com prints de cada tela. A fila em si
(`bukvar_queue.lua`) é comparada com a do app em `spec/queue_ref.json`, gerado por
[`tools/gen_koreader_queue_ref.mjs`](https://github.com/alessandrosangalli/bukvar/blob/main/tools/gen_koreader_queue_ref.mjs):
40 baralhos aleatórios (cartões novos, em aprendizado, em revisão e de antes do FSRS), com contagens, próximo cartão,
memória, prévia dos botões e 258 respostas.

`spec/e2e-drive.sh ~/koreader-teste/lib/koreader ~/caminho/bukvar-dict.sqlite` testa a sincronização contra um
Google falso local (`spec/fake_google.py`): entra com o código, salva uma palavra e sincroniza, recebe uma palavra
"do celular" ao abrir a revisão e confere que a resposta foi para o Drive. A parte pura (login, renovação do token,
arquivo apagado ou estragado no Drive, mescla nos dois sentidos) está em `spec/run.lua`.

`spec/e2e-marks.sh ~/koreader-teste/lib/koreader ~/caminho/bukvar-dict.sqlite` põe três palavras no baralho
(aprendendo, em revisão e aprendida), abre `spec/e2e/teste.html` e `spec/e2e/teste.pdf` e confere o que foi
sublinhado e com que traço, que uma palavra salva depois passa a ser sublinhada e a linha "No seu baralho" do popup.
Passa com o dicionário com o índice `ix_fl` e com o de antes (o teste diz qual caminho usou). As regras
(`bukvar_marks.lua`: categorias, formas de dois lemas, baralho que muda) estão em `spec/run.lua`.

`spec/e2e-update.sh ~/koreader-teste/lib/koreader` testa o atualizador do mesmo jeito, com a internet: instala o
plugin fingindo ser a versão 0.0.1 e sem dicionário, aceita os diálogos e confere que ele se atualizou para o Release
mais recente, baixou o dicionário e que a busca funciona.

Quando o agendador ou o dicionário do app mudarem, regenere os casos no repositório do app (comandos no topo de
[`tools/gen_koreader_ref.mjs`](https://github.com/alessandrosangalli/bukvar/blob/main/tools/gen_koreader_ref.mjs) e
[`tools/gen_koreader_dict_ref.mjs`](https://github.com/alessandrosangalli/bukvar/blob/main/tools/gen_koreader_dict_ref.mjs)).
Os testes do dicionário usam o FFI do LuaJIT e a `libsqlite3` do sistema, no lugar do `lua-ljsqlite3` do KOReader.

## Login do Google Drive (para quem mantém o plugin)

O plugin usa o fluxo de login de *TVs e dispositivos de entrada limitada* do Google, com o escopo `drive.file`.
O cliente OAuth precisa ser do **mesmo projeto do Google Cloud** do app (o `drive.file` vale por projeto: só assim o
plugin enxerga o `bukvar.json` que o app criou):

1. No [Google Cloud Console](https://console.cloud.google.com/apis/credentials), no projeto do app: *Criar
   credenciais → ID do cliente OAuth → TVs e dispositivos de entrada limitada*.
2. A tela de consentimento precisa estar **Em produção**: em *Teste*, o Google invalida o login a cada 7 dias.
   O `drive.file` não é um escopo sensível, então publicar não exige verificação.
3. Guarde o ID e o segredo como *secrets* do repositório (`BUKVAR_GOOGLE_CLIENT_ID` e
   `BUKVAR_GOOGLE_CLIENT_SECRET`); o `release.yml` gera `bukvar_google.lua` com eles dentro do zip. Num app
   instalado o segredo não é secreto de verdade (o Google sabe disso), mas fora do repositório ele não dispara os
   alertas de segredo vazado.

Sem isso, o menu avisa que a versão não tem o login configurado. Para testar com outro cliente, ponha o JSON baixado
do Google Cloud em `koreader/bukvar/google.json`. Os tokens ficam em `koreader/bukvar/drive.json`.

## Lançar uma versão

Crie uma tag `vX.Y.Z` e envie (`git push --tags`): o workflow `release.yml` roda os testes e publica
`bukvar.koplugin.zip` (só os arquivos do plugin, sem `spec/`), com a versão da tag no `_meta.lua` (no repositório
ela é `"dev"`). Os aparelhos com o plugin instalado oferecem a atualização no dia seguinte (ou na hora, pelo menu).
Se o plugin passar a precisar de um dicionário novo, suba `DICT_VERSION` e `DICT_URL` em `bukvar_update.lua`.

## Licença

[AGPL-3.0-or-later](LICENSE), a mesma do KOReader, que carrega o plugin no próprio processo.
Copyright (C) 2026 Alessandro Sangalli.
