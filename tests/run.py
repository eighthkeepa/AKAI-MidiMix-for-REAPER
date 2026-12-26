import sys
import lupa

# Test files to run (paths relative to the repo root). Default: every suite.
files = sys.argv[1:] or ["tests/test_main.lua", "tests/test_probe.lua", "test_midimix_gap.lua", "test_midimix_fx_gap.lua"]
total = 0
for path in files:
    lua = lupa.LuaRuntime(unpack_returned_tuples=True)   # each suite gets its own runtime
    src = open(path, encoding="utf-8").read()
    try:
        fails = lua.execute(src) or 0                    # a suite returns its number of failed checks
    except lupa.LuaError as err:
        print(path + ": Lua error: " + str(err))
        fails = 1
    total += fails
sys.exit(1 if total else 0)
