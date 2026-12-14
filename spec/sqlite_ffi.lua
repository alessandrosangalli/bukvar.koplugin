-- O pedaço da interface do lua-ljsqlite3 (que vem no KOReader) usado por bukvar_dict.lua, sobre a libsqlite3 do
-- sistema via FFI do LuaJIT. Só para os testes rodarem fora do KOReader.
local ffi = require("ffi")

ffi.cdef[[
typedef struct sqlite3 sqlite3;
typedef struct sqlite3_stmt sqlite3_stmt;
int sqlite3_open_v2(const char *filename, sqlite3 **ppDb, int flags, const char *zVfs);
int sqlite3_close(sqlite3*);
int sqlite3_prepare_v2(sqlite3 *db, const char *zSql, int nByte, sqlite3_stmt **ppStmt, const char **pzTail);
int sqlite3_bind_text(sqlite3_stmt*, int, const char*, int, void(*)(void*));
int sqlite3_step(sqlite3_stmt*);
int sqlite3_reset(sqlite3_stmt*);
int sqlite3_clear_bindings(sqlite3_stmt*);
int sqlite3_finalize(sqlite3_stmt*);
int sqlite3_column_count(sqlite3_stmt*);
int sqlite3_column_type(sqlite3_stmt*, int iCol);
const unsigned char *sqlite3_column_text(sqlite3_stmt*, int iCol);
int sqlite3_column_bytes(sqlite3_stmt*, int iCol);
const char *sqlite3_errmsg(sqlite3*);
]]

local lib
for _, name in ipairs({ "sqlite3", "libsqlite3.so.0", "libsqlite3.so", "libsqlite3.dylib" }) do
    local ok, l = pcall(ffi.load, name)
    if ok then lib = l; break end
end
assert(lib, "libsqlite3 não encontrada")

local SQLITE_ROW, SQLITE_DONE, SQLITE_NULL = 100, 101, 5
local TRANSIENT = ffi.cast("void(*)(void*)", -1)

local Stmt = {}
Stmt.__index = Stmt
function Stmt:reset() lib.sqlite3_reset(self.ptr); return self end
function Stmt:clearbind() lib.sqlite3_clear_bindings(self.ptr); return self end
function Stmt:bind1(i, v)
    assert(lib.sqlite3_bind_text(self.ptr, i, v, #v, TRANSIENT) == 0)
    return self
end
function Stmt:step()
    local rc = lib.sqlite3_step(self.ptr)
    if rc == SQLITE_DONE then return nil end
    assert(rc == SQLITE_ROW, ffi.string(lib.sqlite3_errmsg(self.db)))
    local row = {}
    for i = 0, lib.sqlite3_column_count(self.ptr) - 1 do
        if lib.sqlite3_column_type(self.ptr, i) ~= SQLITE_NULL then
            row[i + 1] = ffi.string(lib.sqlite3_column_text(self.ptr, i), lib.sqlite3_column_bytes(self.ptr, i))
        end
    end
    return row
end
function Stmt:close() lib.sqlite3_finalize(self.ptr) end

local Conn = {}
Conn.__index = Conn
function Conn:prepare(sql)
    local p = ffi.new("sqlite3_stmt*[1]")
    assert(lib.sqlite3_prepare_v2(self.db, sql, #sql, p, nil) == 0, ffi.string(lib.sqlite3_errmsg(self.db)))
    return setmetatable({ ptr = p[0], db = self.db }, Stmt)
end
function Conn:close() lib.sqlite3_close(self.db) end

local M = {}
function M.open(path)
    local p = ffi.new("sqlite3*[1]")
    assert(lib.sqlite3_open_v2(path, p, 1 --[[READONLY]], nil) == 0, "não abriu " .. path)
    return setmetatable({ db = p[0] }, Conn)
end
return M
