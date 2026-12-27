#!/usr/bin/env python3
"""Offline tests for the pure logic in sugarplum-vm-input.py (no /dev/uinput needed)."""
import importlib.util
import pathlib
import sys

sys.dont_write_bytecode = True
path = pathlib.Path(__file__).with_name("sugarplum-vm-input.py")
spec = importlib.util.spec_from_file_location("aqua_vm_input", path)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)


def raises(fn, *args):
    try:
        fn(*args)
    except ValueError:
        return True
    return False


assert m.parse_point("702,528") == ((702, 528), None)
assert m.parse_point("702,528,784,596") == ((702, 528), (784, 596))
assert m.parse_point("-3,4") == ((-3, 4), None)
for bad in ("1", "1,2,3", "a,b", "1,2,3,x", ""):
    assert raises(m.parse_point, bad), bad
assert m.parse_key_codes(["3", "-3", "126", "-126"]) == [3, -3, 126, -126]
for bad in ("0", "127", "-127", "x", "1.5"):
    assert raises(m.parse_key_codes, [bad]), bad
assert m.parse_fractions("0.5,1") == (0.5, 1.0)
for bad in ("0.5", "2,0", "a,b", "-0.1,0"):
    assert raises(m.parse_fractions, bad), bad
assert m.last_position("pointer at 1,2\nx\npointer at -5,300 z") == (-5, 300)
assert m.last_position("nothing") is None

a1, a2 = round(0.4 * 65535), round(0.6 * 65535)
cal = m.calibrate((a1, a1), (1367, 803), (a2, a2), (2051, 1232))
for target in ((1367, 803), (2051, 1232), (1709, 1017), (702, 528), (0, 0)):
    ax, ay = m.abs_for(cal, *target)
    px = cal[0][0] * ax + cal[0][1]
    py = cal[1][0] * ay + cal[1][1]
    assert abs(px - target[0]) <= 1 and abs(py - target[1]) <= 1, (target, px, py)
assert abs(m.abs_for(cal, 1709, 1017)[0] - 32768) <= 2
assert m.abs_for(cal, 100000, -100000) == (65535, 0)
assert m.abs_for(cal, 702, 528, (10, -10)) != m.abs_for(cal, 702, 528)
assert raises(m.calibrate, (a1, a1), (100, 100), (a2, a2), (120, 400))
assert raises(m.calibrate, (a1, a1), (100, 100), (a2, a2), (400, 120))
assert raises(m.calibrate, (a1, a1), (100, 100), (a1, a2), (400, 400))
assert m.within((10, 10), (11, 9)) and not m.within((10, 10), (12, 10)) and not m.within(None, (0, 0))
a = m.parse_args(["keys", "125", "-125"])
assert a.codes == [125, -125] and a.deadline == 8.0
a = m.parse_args(["keys", "--deadline", "3", "-3", "3"])
assert a.codes == [-3, 3] and a.deadline == 3.0
a = m.parse_args(["keys", "--pointer-log", "/tmp/log", "54", "500,185", "-54"])
assert a.codes == [54, "500,185", -54] and a.pointer_log == "/tmp/log"
a = m.parse_args(["mouse", "--deadline", "3", "/tmp/log", "1,2"])
assert a.deadline == 3.0 and a.points == [((1, 2), None)] and a.log == "/tmp/log"
a = m.parse_args(["wheel", "/tmp/log", "560,400", "-5"])
assert (a.point, a.notches, a.gap, a.horizontal, a.deadline) == ((560, 400), -5, 50.0, False, 15.0)
a = m.parse_args(["wheel", "--deadline", "3", "--gap", "20", "--horizontal", "/tmp/log", "1,2", "3"])
assert (a.notches, a.gap, a.horizontal, a.deadline) == (3, 20.0, True, 3.0)
a = m.parse_args(["touchpad", "/tmp/log", "560,400", "0,-15"])
assert a.point == (560, 400) and a.movement == (0.0, -15.0) and a.rest == 0
assert m.parse_args(["touchpad", "--", "/tmp/log", "1,2", "-5,0"]).movement == (-5.0, 0.0)

# The fingers go as far as asked, never far at once, and stay on the touchpad.
for bad in ("0,0", "61,0", "0,41", "1", "1,2,3", "a,b", "nan,1", "inf,1"):
    assert raises(m.parse_millimetres, bad), bad
unit = m.PAD_RESOLUTION
for dx, dy in ((0, 15), (0, -40), (60, 0), (-60, 40), (0.2, 0)):
    path = m.finger_path(dx, dy)
    assert (path[-1][0] - path[0][0], path[-1][1] - path[0][1]) == (dx * unit, dy * unit), path
    for (x1, y1), (x2, y2) in zip(path, path[1:]):
        assert max(abs(x2 - x1), abs(y2 - y1)) <= m.FINGER_STEP_MM * unit + 1
    for x, y in path:
        assert m.PAD_MARGIN * unit <= x <= (m.PAD_WIDTH - m.PAD_MARGIN - m.FINGER_GAP) * unit
        assert m.PAD_MARGIN * unit <= y <= (m.PAD_HEIGHT - m.PAD_MARGIN) * unit


class FakeDevice(m.Device):
    """A device that notes its events, a list for each report."""

    def __init__(self, command, deadline):
        self.command, self.limit, self.fd = command, m.START + deadline, None
        self.pressed_keys, self.others, self.reports = set(), [], [[]]

    def another(self):
        self.others.append(FakeDevice(self.command, 1000))
        return self.others[-1]

    def ioctl(self, request, arg=0):
        pass

    def emit(self, event_type, code, value):
        if event_type == m.EV_SYN:
            self.reports.append([])
        else:
            self.reports[-1].append((event_type, code, value))


class FakePointer:
    def __init__(self, device, tail):
        pass

    def calibrate(self):
        pass

    def settle(self, x, y):
        return x, y


def events(command, *argv):
    """The reports of a run, and those of its second device."""
    device = FakeDevice(command, 1000)
    getattr(m, f"run_{command}")(device, m.parse_args([command, "--", "/dev/null", *argv]))
    return device.reports[:-1], [other.reports[:-1] for other in device.others]


m.Pointer, m.LogTail, m.status, m.time.sleep = FakePointer, str, lambda *_: None, lambda _: None
# Down is negative for the kernel's vertical wheel.
assert events("wheel", "1,2", "3") == ([[(m.EV_REL, m.REL_WHEEL, -1)]] * 3, [])
assert events("wheel", "1,2", "-2") == ([[(m.EV_REL, m.REL_WHEEL, 1)]] * 2, [])
pointer, [pad] = events("touchpad", "1,2", "0,15")
assert pointer == [] and len(pad) == 1 + 30 + 1
for report in pad[:-1]:
    slots = [n for n, event in enumerate(report) if event[1] == m.ABS_MT_SLOT]
    assert [report[n][2] for n in slots][-2:] == [0, 1]
assert {(m.EV_ABS, m.ABS_MT_TRACKING_ID, 1), (m.EV_ABS, m.ABS_MT_TRACKING_ID, 2), (m.EV_KEY, m.BTN_TOUCH, 1),
        (m.EV_KEY, m.BTN_TOOL_DOUBLETAP, 1)} <= set(pad[0])
assert pad[-1] == [
    (m.EV_ABS, m.ABS_MT_SLOT, 0), (m.EV_ABS, m.ABS_MT_TRACKING_ID, -1),
    (m.EV_ABS, m.ABS_MT_SLOT, 1), (m.EV_ABS, m.ABS_MT_TRACKING_ID, -1),
    (m.EV_KEY, m.BTN_TOUCH, 0), (m.EV_KEY, m.BTN_TOOL_DOUBLETAP, 0),
]
# Fingers that rest first do the same, and are lifted that much later.
sleeps = []
m.time.sleep = sleeps.append
device = FakeDevice("touchpad", 1000)
m.run_touchpad(device, m.parse_args(["touchpad", "--rest", "150", "/dev/null", "1,2", "0,15"]))
assert device.others[0].reports[:-1] == pad
assert sleeps[-31:] == [m.FINGER_STEP_S] * 30 + [0.15]
print("python input tests passed")
sys.exit(0)
