#!/usr/bin/env python3
"""The clicks of `just vm-test menu-perf` on real macOS, and what they took.

  menu-perf.py drive finder|calculator     guest side, run by scenario.sh (menu-perf-finder, menu-perf-calculator)
  menu-perf.py report DIR...               Mac side: one line per number for each output directory of remote-scenario.sh

The coordinates, pauses and rounds are those of run_menu_perf in harness/tests/sugarplum-vm-menus.sh and the input helper, so the
numbers compare with those of harness/tests/sugarplum-vm-menu-perf.py. Change them together. The times are those of the tracer in the
app: from the time stamp of the input event to the call that orders the menu in. The compositor's log, which the other tool reads, has
the time at which the server gets both, so they differ by the way of one message.
"""
import glob
import json
import math
import os
import socket
import sys
import time

APPS = {
    "finder": {
        "opens": [124, 165, 218],
        "rapid": [120, 162, 206, 256, 294, 363],
        "sweep_to": 395,
        "hover": ((249, 36), (249, 102)),
    },
    "calculator": {
        "opens": [155, 198, 245],
        "rapid": [155, 198, 245, 304, 439, 498],
        "sweep_to": 510,
        "hover": ((266, 36), (266, 82)),
    },
}
BAR_Y = 12
BAR_HEIGHT = 24
REPEATS = 5
ROUNDS = 2
# The input helper's clicks are this far apart.
RAPID_PERIOD_S = 0.151
RATE_HZ = 60
ESCAPE = 53
MENU_LEVEL = 101


class Probe:
    def __init__(self):
        connection = socket.socket(socket.AF_UNIX)
        connection.connect(os.environ.get("SUGARPLUM_HARNESS_PROBE_SOCKET", "/tmp/sugarplum-probe.sock"))
        self.stream = connection.makefile("rw")

    def post(self, action, **options):
        self.stream.write(json.dumps(dict(options, cmd="post", action=action)) + "\n")
        self.stream.flush()
        reply = json.loads(self.stream.readline())
        if not reply.get("ok"):
            raise SystemExit(f"post {action} failed: {reply}")

    def click(self, x):
        self.post("click", x=x, y=BAR_Y, settle=0.02, hold=0.03)

    def escape(self):
        self.post("key", keycode=ESCAPE)

    def move(self, start, end, seconds, period):
        """Move back and forth between two points, one crossing every `period` seconds."""
        began = time.monotonic()
        while True:
            elapsed = time.monotonic() - began
            if elapsed >= seconds:
                return
            phase = (elapsed / period) % 2
            t = phase if phase <= 1 else 2 - phase
            self.post("move", x=start[0] + (end[0] - start[0]) * t, y=start[1] + (end[1] - start[1]) * t)
            time.sleep(1 / RATE_HZ)


def drive(app):
    points = APPS[app]
    probe = Probe()

    # The guest's Python has a monotonic clock that starts with the process, so the marks have the wall clock. The tracer has both.
    def mark(name):
        print(f"MARK {name} {time.time_ns()}", flush=True)

    mark("rapid")
    due = time.monotonic()
    for x in points["rapid"] * REPEATS:
        time.sleep(max(due - time.monotonic(), 0))
        probe.click(x)
        due += RAPID_PERIOD_S
    time.sleep(4)
    probe.escape()
    time.sleep(1)

    mark("sweep")
    probe.click(points["opens"][0])
    time.sleep(1)
    mark("sweep-move")
    probe.move((points["opens"][0], BAR_Y), (points["sweep_to"], BAR_Y), 5, 5)
    time.sleep(1)
    probe.escape()
    time.sleep(1)

    for _ in range(ROUNDS):
        for number, x in enumerate(points["opens"]):
            mark("open")
            probe.click(x)
            time.sleep(1)
            if number == 2:
                mark("hover")
                probe.move(*points["hover"], 3, 0.4)
                mark("hover-end")
                time.sleep(0.4)
            probe.escape()
            time.sleep(1)
    mark("end")


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[max(math.ceil(fraction * len(ordered)) - 1, 0)]


def summary(name, values):
    if not values:
        return f"{name} none"
    return (
        f"{name} n={len(values)} p50={percentile(values, 0.5):.0f}ms p90={percentile(values, 0.9):.0f}ms max={max(values):.0f}ms"
    )


def read_calls(folder, app):
    calls = []
    for path in glob.glob(os.path.join(folder, "trace-menu-perf", f"{app.capitalize()}-*.jsonl")):
        with open(path) as lines:
            calls += [json.loads(line) for line in lines if line.endswith("}\n")]
    return sorted((call for call in calls if "args" in call), key=lambda call: call["ns"])


def read_marks(path, calls):
    """The marks as (name, time), on the clock of the calls."""
    offset = percentile([call["ns"] - call["ms"] * 1_000_000 for call in calls], 0.5)
    with open(path) as lines:
        return [(line.split()[1], int(line.split()[2]) + offset) for line in lines if line.startswith("MARK ")]


def window_of(args):
    """The window of a call. The tracer calls it `id` in the functions that it has no wrapper of its own for."""
    return args.get("wid", args.get("id"))


def read_shows(calls):
    """When a menu was ordered in, as (time, window). A menu is a window that is ever at the level of menus."""
    menus = set()
    for call in calls:
        args = call["args"]
        if call["fn"] in ("SLSSetWindowLevel", "SLSTransactionSetWindowLevel") and args.get("level") == MENU_LEVEL:
            menus.add(window_of(args))
        elif call["fn"] == "SLSSetWindowProperty" and args.get("key") == "FadeDuration":
            menus.add(window_of(args))
    shows = []
    for call in calls:
        name, args = call["fn"], call["args"]
        if name == "SLSOrderWindowList":
            shows += [(call["ns"], item["wid"]) for item in args["list"] if item["op"] != 0]
        elif name == "SLSOrderFrontConditionally":
            shows.append((call["ns"], window_of(args)))
        elif name in ("SLSOrderWindow", "SLSTransactionOrderWindow") and args.get("op", args.get("mode")) not in (0, None):
            shows.append((call["ns"], window_of(args)))
    return [show for show in shows if show[1] in menus], menus


def report(folder, app):
    calls = read_calls(folder, app)
    marks = read_marks(os.path.join(folder, f"menu-perf-{app}-marks.txt"), calls)
    shows, menus = read_shows(calls)
    events = [call["args"]["event"] for call in calls if call["fn"] == "SLEventCreateNextEvent" and call["args"].get("event")]
    ms = 1e6

    def between(start, end, times):
        return [entry for entry in times if start <= entry[0] < end]

    presses = [(event["timestamp"], event["loc"]["x"]) for event in events if event["type"] == 1]
    moves = [(event["timestamp"], event["loc"]["x"]) for event in events if event["type"] == 5 and event["loc"]["y"] < BAR_HEIGHT]
    print(f"== {folder} {app}: {len(menus)} menus")
    opens, gaps = [], []
    for (name, start), (_, end) in zip(marks, marks[1:]):
        shown = between(start, end, shows)
        if name == "rapid":
            clicks = between(start, end, presses)
            period = (clicks[-1][0] - clicks[0][0]) / ms / (len(clicks) - 1)
            behind = max(shown[-1][0] - clicks[-1][0], 0) / ms
            print(f"CLICKS {len(clicks)} every {period:.0f}ms MENUS {len(shown)}")
            print(f"BACKLOG last menu {behind:.0f}ms after the last click")
        elif name == "sweep-move":
            seen, times = set(), []
            for when, menu in shown:
                before = [stamp for stamp, _ in between(start, when, moves)]
                if menu not in seen and before:
                    times.append((when - before[-1]) / ms)
                seen.add(menu)
            print(summary("SUMMARY bar-sweep (from the move that opened it)", times))
        elif name == "open":
            press = between(start, end, presses)
            if press and shown:
                opens.append((shown[0][0] - press[0][0]) / ms)
        elif name == "hover":
            # The app redraws the menu bar at each item that the pointer comes to, so this is the pace of the pointer.
            flushed = [
                call["ns"]
                for call in calls
                if call["fn"].startswith("SLSFlushWindow") and start <= call["ns"] < end
            ]
            gaps += [(b - a) / ms for a, b in zip(flushed, flushed[1:])]
    print(summary("SUMMARY open", opens))
    print(summary("SUMMARY hover-gap", gaps))


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "drive" and sys.argv[2] in APPS:
        drive(sys.argv[2])
    elif len(sys.argv) > 2 and sys.argv[1] == "report":
        for folder in sys.argv[2:]:
            for app in APPS:
                if os.path.exists(os.path.join(folder, f"menu-perf-{app}-marks.txt")):
                    report(folder, app)
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
