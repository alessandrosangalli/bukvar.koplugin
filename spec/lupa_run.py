"""Roda spec/run.lua no LuaJIT 2.1 do pacote `lupa`, para quem não tem luajit instalado.

    cd koreader/bukvar.koplugin && TZ=America/Sao_Paulo uv run --no-project --with lupa python -I spec/lupa_run.py
"""
import sys

from lupa import luajit21

lua = luajit21.LuaRuntime()
code = open("spec/run.lua", encoding="utf-8").read()
try:
    lua.execute(code)
except SystemExit:
    raise
except Exception as e:  # erro de Lua (assert, error)
    print(e)
    sys.exit(1)
