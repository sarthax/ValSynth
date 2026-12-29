"""Run the offline tests: py -3 tests/run.py   (needs: pip install lupa)"""
import os
import tempfile
from pathlib import Path

from lupa import luajit21

root = Path(__file__).resolve().parents[1].as_posix()

with tempfile.TemporaryDirectory(dir=Path(root) / "tests") as scratch:
    scratch = Path(scratch).as_posix()
    # The addon builds Windows paths; make the folder they name exist.
    target = os.path.join(scratch, "config\\addons\\valsynth\\Tester_4242\\")
    os.makedirs(target, exist_ok=True)
    lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
    test = lua.eval("function(p, r, s) return assert(loadfile(p))(r, s) end")
    print(f"{test(root + '/tests/test_addon.lua', root, scratch)} checks passed")
