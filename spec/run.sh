#!/bin/sh
# Testa o port do agendador nos fusos dos casos de referência.
# Usa `luajit` (ou `lua`) se houver; senão o LuaJIT do pacote Python `lupa`, via uv.
set -e
cd "$(dirname "$0")/.."
if command -v luajit >/dev/null 2>&1; then run() { luajit spec/run.lua; }
elif command -v lua >/dev/null 2>&1; then run() { lua spec/run.lua; }
else run() { uv run -q --no-project --with lupa python -I spec/lupa_run.py; }
fi
for tz in America/Sao_Paulo Europe/Berlin; do
  echo "== TZ=$tz"
  TZ=$tz run
done
