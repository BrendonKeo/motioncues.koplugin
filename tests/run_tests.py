"""Run with system Lua 5.x. Python fallback uses liblua5.4 (no pip dependencies)."""
import ctypes as C
import ctypes.util
import pathlib
import shutil
import subprocess
import os
import sys
os.chdir(pathlib.Path(__file__).resolve().parents[1])
script = "tests/benchmark_motioncues.lua" if "--benchmark" in sys.argv else "tests/test_motioncues.lua"
for exe in ("luajit","lua5.1","lua","lua5.4"):
    if shutil.which(exe):
        sys.exit(subprocess.call([exe,script]))
libname=ctypes.util.find_library("lua5.4")
if not libname:
    raise SystemExit("Install LuaJIT or Lua 5.4 to run these tests.")
lua=C.CDLL(libname)
lua.luaL_newstate.restype=C.c_void_p
L=lua.luaL_newstate()
lua.luaL_openlibs.argtypes=[C.c_void_p]
lua.luaL_loadfilex.argtypes=[C.c_void_p,C.c_char_p,C.c_char_p]
lua.lua_pcallk.argtypes=[C.c_void_p,C.c_int,C.c_int,C.c_int,C.c_longlong,C.c_void_p]
lua.lua_tolstring.argtypes=[C.c_void_p,C.c_int,C.c_void_p]
lua.lua_tolstring.restype=C.c_char_p
lua.lua_close.argtypes=[C.c_void_p]
try:
    lua.luaL_openlibs(L)
    err=lua.luaL_loadfilex(L,os.fsencode(script),None) or lua.lua_pcallk(L,0,-1,0,0,None)
    if err:
        print(lua.lua_tolstring(L,-1,None).decode(errors="replace"),file=sys.stderr)
        sys.exit(1)
finally:
    lua.lua_close(L)
