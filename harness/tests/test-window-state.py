#!/usr/bin/env python3
"""Offline tests for sugarplum-vm-window-state.py on synthetic window lists."""
import contextlib
import importlib.util
import io
import json
import pathlib
import sys
import tempfile

sys.dont_write_bytecode = True
path = pathlib.Path(__file__).with_name("sugarplum-vm-window-state.py")
spec = importlib.util.spec_from_file_location("window_state", path)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


def win(number, pid, tier="below_dock", ordered=True, bar=False, at=(10, 20, 300, 200), level=0):
    x, y, w, h = at
    return {
        "number": number,
        "level": level,
        "owner_pid": pid,
        "tier": tier,
        "ordered_in": ordered,
        "onscreen": tier != "off_screen",
        "menu_bar_image": bar,
        "bounds": {"x": x, "y": y, "w": w, "h": h},
    }


def run(windows, *args):
    with tempfile.TemporaryDirectory() as directory:
        file = pathlib.Path(directory) / "w.json"
        file.write_text(json.dumps({"count": len(windows), "windows": windows}))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            status = m.main([*args, str(file)])
        return status, out.getvalue().split("\n")[:-1]


# Front to back: a sheet and its document of TextEdit (pid 7), a Calculator window (pid 9) under them, the
# Dock, a menu bar image, and a minimized (ordered out) window of TextEdit.
LIST = [
    win(103, 7, at=(30, 40, 200, 100), level=3),
    win(102, 7, at=(10, 20, 586, 476)),
    win(110, 9),
    win(50, 3, tier="dock"),
    win(60, 7, bar=True),
    win(101, 7, tier="off_screen", ordered=False),
]


def refused(windows, *args):
    """The message of a command that must exit 2 and print nothing else."""
    err = io.StringIO()
    with contextlib.redirect_stderr(err):
        assert run(windows, *args) == (2, []), args
    return err.getvalue()


def check_covered():
    def covered(windows):
        return run(windows, "covered", "--wid", "110", "--pid", "9")

    calculator = win(110, 9, at=(171, 51, 232, 321))
    desktop = win(116, 7, at=(0, 0, 1280, 800), level=-2147483603)
    alert = win(117, 7, at=(510, 119, 260, 284))
    assert covered([alert, desktop, calculator]) == (0, ["116"]), "a full-screen window in front hides it"
    assert covered([alert, calculator, desktop]) == (1, []), "the same window behind does not"
    assert covered([calculator]) == (1, [])
    # The frontmost of several, one with exactly the same bounds, one of its own process.
    same = win(118, 9, at=(171, 51, 232, 321))
    assert covered([same, desktop, calculator]) == (0, ["118"])
    # Overlapping, and one short on each side in turn: none contains the whole window.
    for at in [
        (200, 100, 600, 600),
        (172, 51, 231, 321),
        (171, 52, 232, 320),
        (171, 51, 231, 321),
        (171, 51, 232, 320),
    ]:
        assert covered([win(119, 7, at=at), calculator]) == (1, []), at
    # Only app windows on screen count, as elsewhere.
    screen = (0, 0, 1280, 800)
    others = [
        win(50, 3, tier="dock", at=screen, level=20),
        win(60, 7, bar=True, at=screen),
        win(101, 7, tier="off_screen", ordered=False, at=screen),
    ]
    assert covered([*others, calculator]) == (1, [])
    # A window that is not on screen, unknown or another process's is never "not covered".
    hidden = win(110, 9, tier="off_screen", ordered=False)
    assert "110" in refused([desktop, hidden], "covered", "--wid", "110", "--pid", "9")
    assert "111" in refused([desktop, calculator], "covered", "--wid", "111", "--pid", "9")
    assert "110" in refused([desktop, calculator], "covered", "--wid", "110", "--pid", "7")
    assert "110" in refused([], "covered", "--wid", "110", "--pid", "9")
    assert "window number" in refused([calculator], "covered", "--pid", "9")


def check_new():
    document = win(102, 7, at=(118, 54, 601, 491))
    sheet = win(103, 7, at=(228, 110, 382, 379))
    windows = [sheet, document]

    def new(windows, *args):
        return run(windows, "new", "--known", "102", *args, "--pid", "7")

    found = (0, ["103 228 110 382 379"])
    assert new(windows, "--size", "382x379") == found
    assert new(windows, "--size", "378x383") == found
    assert new(windows, "--size", "377x379") == (1, [])
    assert new(windows, "--size", "382x384") == (1, [])
    assert new(windows, "--min-width", "382") == found
    assert new(windows, "--min-width", "383") == (1, [])
    assert new(windows, "--size", "382x379", "--min-width", "300", "--on", "102") == found
    # Not centred, above the document or below it.
    for x, y in [(231, 110), (225, 110), (228, 53), (228, 545)]:
        assert new([win(103, 7, at=(x, y, 382, 379)), document], "--on", "102") == (1, []), (x, y)
    # No such window to be on, or another process's.
    assert new(windows, "--on", "105") == (1, [])
    assert new([sheet, win(104, 9, at=(118, 54, 601, 491))], "--on", "104") == (1, [])


def check_not_a_list():
    """A file without a window list must not pass for a list with no windows, which would say that a window has closed."""
    with tempfile.TemporaryDirectory() as directory:
        file = pathlib.Path(directory) / "w.json"
        for text in ["", "{", "[]", "null", "{}", '{"windows": null}', '{"windows": {}}']:
            file.write_text(text)
            for args in [["windows"], ["present", "--wid", "102"], ["new"]]:
                out, err = io.StringIO(), io.StringIO()
                with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                    assert m.main([*args, "--pid", "7", str(file)]) == 2, (text, args)
                assert out.getvalue() == "" and str(file) in err.getvalue(), (text, args)
    assert run([], "windows", "--pid", "7") == (0, []), "an empty list is one"


def main():
    assert run(LIST, "windows", "--pid", "7") == (0, ["103 30 40 200 100", "102 10 20 586 476"])
    assert run(LIST, "windows", "--pid", "9") == (0, ["110 10 20 300 200"])
    assert run(LIST, "windows", "--pid", "5") == (0, [])
    assert run(LIST, "present", "--wid", "102", "--pid", "7")[0] == 0
    assert run(LIST, "present", "--wid", "101", "--pid", "7")[0] == 1, "an ordered-out window is not on screen"
    assert run(LIST, "present", "--wid", "110", "--pid", "7")[0] == 1, "another process's window is not TextEdit's"
    assert run(LIST, "new", "--known", "102", "--pid", "7") == (0, ["103 30 40 200 100"])
    assert run(LIST, "new", "--known", "102 103", "--pid", "7") == (1, [])
    assert run(LIST, "above", "--wid", "102", "--pid", "7") == (0, ["103"])
    assert run(LIST, "above", "--wid", "110", "--pid", "7") == (0, ["102"])
    assert run(LIST, "above", "--wid", "103", "--pid", "7")[0] == 1, "nothing is above the front window"
    assert run(LIST, "above", "--wid", "101", "--pid", "7")[0] == 1, "an off screen window has no neighbour"
    assert run(LIST, "above", "--wid", "50", "--pid", "7")[0] == 1, "the Dock is not an app window"
    check_covered()
    check_new()
    assert run(LIST, "level", "--wid", "103", "--pid", "7") == (0, ["3"])
    assert run(LIST, "level", "--wid", "110", "--pid", "7")[0] == 1
    assert run(LIST, "above", "--pid", "7")[0] == 2
    # The front window at level 0, whoever owns it: not the sheet at level 3 or a menu above it.
    assert run(LIST, "front") == (0, ["7 102"])
    assert run([win(120, 9, tier="above_dock", level=101), win(110, 9), win(102, 7)], "front") == (0, ["9 110"])
    none = [win(60, 7, bar=True), win(103, 7, level=3), win(50, 3, tier="dock", level=20), win(101, 7, tier="off_screen", ordered=False)]
    assert run(none, "front") == (1, []), "none of these is an app window on screen at level 0"
    assert run([], "front") == (1, [])
    with contextlib.redirect_stderr(io.StringIO()):
        try:
            run(LIST, "windows")
        except SystemExit as stopped:
            assert stopped.code == 2
        else:
            raise AssertionError("only front may go without --pid")
    assert m.main(["windows", "--pid", "7", "/nonexistent.json"]) == 2
    check_not_a_list()
    print("window state tests ok")


main()
