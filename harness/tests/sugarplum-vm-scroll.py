#!/usr/bin/env python3
# Says for `just vm-test scroll` whether a scroll reached the app and moved its text (stdlib only).
#
#   sugarplum-vm-scroll.py moved WIDTH BEFORE AFTER
#        How many rows the text of one picture is lower in the other, less than 0 if it is higher. The files are raw 8-bit gray
#        pixels, WIDTH to a row, with dark text on a light ground. Exit 1 if there is no text or the pictures do not show
#        parts of the same one.
#   sugarplum-vm-scroll.py delivered --from-line N --pid PID --wid WID --notches N|--fingers MM LOG
#        Reads the compositor's lines about scrolls (`scroll pid=.. wid=.. x=.. y=.. phase=..`) from line N of LOG on, prints
#        `events=N points=X,Y phases=.. expected=..` and exits 0 if they are what the device did, all are for that window, and
#        none was for nobody (`scroll without a target`). A wheel turned by so many notches gives an event for each, with no
#        phase, and more points than notches, since it is accelerated. Two fingers that moved so many mm give one gesture that
#        began, changed and ended, of about as many points as POINTS_PER_MM says.
#   sugarplum-vm-scroll.py --self-test
# Down is the way a wheel turned down or fingers moved down scroll, which is towards the start of the document. The text moves
# down then, and notches, mm and points are more than 0.
# Exit codes: 0 yes, 1 no, 2 usage or a file that cannot be read.
import argparse
import re
import sys

DARK = 128
# The text at the best distance has at most this share of its dark pixels elsewhere. A blinking caret needs some.
MOST_DIFFERENT = 0.25
# Two pictures must have at least this share of their rows in common, so that a few alike lines do not count.
LEAST_COMMON = 0.2
SCROLL = re.compile(r"\bscroll pid=(\d+) wid=(\d+) x=(-?\d+) y=(-?\d+) phase=(\w+)")
NO_TARGET = "scroll without a target x="
# Libinput reports a touchpad's movement in the counts of a mouse of 1000 dpi, slowed down to 0.2968 of that. The compositor
# takes a count for a point. That is 5.84 points for each half mm that sugarplum-vm-input.py moves the fingers at a time.
POINTS_PER_MM = 1000 / 25.4 * 0.2968
# How much of that must arrive, from and to. Libinput keeps the first mm or two, by which it tells a scroll from a pinch.
SHARES = (0.75, 1.05)


def dark_rows(pixels, width):
    """The rows of a picture, each as an integer with a bit for every pixel of text."""
    if width <= 0 or not pixels or len(pixels) % width:
        raise ValueError(f"{len(pixels)} pixels are no rows of {width}")
    rows = []
    for start in range(0, len(pixels), width):
        row = 0
        for value in pixels[start:start + width]:
            row = row << 1 | (value < DARK)
        rows.append(row)
    return rows


def moved(before, after):
    """How many rows lower the text of `before` is in `after`, or None if it is not there."""
    if len(before) != len(after):
        raise ValueError(f"{len(before)} and {len(after)} rows")
    height = len(before)
    furthest = height - max(1, round(height * LEAST_COMMON))
    best = None
    # The least distance first, so that it wins between equals.
    for distance in sorted(range(-furthest, furthest + 1), key=abs):
        old = before[max(0, -distance):height - max(0, distance)]
        new = after[max(0, distance):height - max(0, -distance)]
        text = sum((a.bit_count() + b.bit_count()) for a, b in zip(old, new))
        if not text:
            continue
        different = sum((a ^ b).bit_count() for a, b in zip(old, new)) / text
        if best is None or different < best[0]:
            best = (different, distance)
    return best[1] if best and best[0] <= MOST_DIFFERENT else None


def delivered(lines, pid, wid, notches=None, millimetres=None):
    """Whether the scrolls in these lines are what turning a wheel by so many notches, or moving two fingers so many mm, must
    give, and a summary of them."""
    events = []
    lost = 0
    for line in lines:
        match = SCROLL.search(line)
        if match:
            to_pid, to_wid, x, y = (int(group) for group in match.groups()[:4])
            events.append((x, y, (to_pid, to_wid), match[5]))
        lost += NO_TARGET in line
    phases = [event[3] for event in events]
    points = sum(event[0] for event in events), sum(event[1] for event in events)
    summary = f"events={len(events)} points={points[0]},{points[1]} phases={','.join(dict.fromkeys(phases)) or 'none'}"
    others = sorted({event[2] for event in events} - {(pid, wid)})
    if others:
        summary += " others=" + ",".join(f"{other[0]}/{other[1]}" for other in others)
    if lost:
        summary += f" without_target={lost}"
    if notches is not None:
        # One point for each notch is what a wheel scrolls that is not accelerated.
        right = len(events) == abs(notches) and set(phases) == {"None"} and points[1] * sign(notches) > abs(notches)
        summary += f" expected={abs(notches)} events, over {abs(notches)} points"
    else:
        least, most = (round(abs(millimetres) * POINTS_PER_MM * share) for share in SHARES)
        right = (
            len(phases) > 2 and phases[0] == "Began" and phases[-1] == "Ended" and set(phases[1:-1]) == {"Changed"}
            and least <= points[1] * sign(millimetres) <= most
        )
        summary += f" expected=one gesture, {least} to {most} points"
    return right and not others and not lost, summary


def sign(amount):
    return 1 if amount > 0 else -1


def self_test():
    # Five lines of text that differ, 4 rows each with a blank one between.
    glyphs = [0b0110, 0b1001, 0b1110, 0b0101, 0b1011]
    text = [row for n, glyph in enumerate(glyphs * 2) for row in (glyph, n + 1, glyph ^ 15, n + 3, 0)]

    def picture(first, rows=30):
        return text[first:first + rows]

    def raw(rows):
        return bytes(0 if row >> bit & 1 else 255 for row in rows for bit in (3, 2, 1, 0))

    assert dark_rows(raw([0b1010, 0, 0b0001]), 4) == [0b1010, 0, 0b0001]
    for first, second in ((20, 13), (13, 20), (5, 5), (0, 20)):
        assert moved(picture(first), picture(second)) == first - second, (first, second)
    # A caret that comes or goes changes nothing.
    caret = [row | 1 << 5 if 3 <= n < 7 else row for n, row in enumerate(picture(13))]
    assert moved(picture(20), caret) == 7 and moved(caret, picture(20)) == -7
    assert moved([0] * 30, [0] * 30) is None
    assert moved(picture(0), [0b110011 << 4] * 30) is None
    for bad in ((b"", 4), (b"abc", 2), (b"abc", 0)):
        try:
            dark_rows(*bad)
        except ValueError:
            continue
        raise AssertionError(bad)

    stamp = "2026-12-27T02:39:44.451666Z DEBUG sugarplum_windowserver_base::input: "

    def scrolls(*events, wid=106):
        lines = [stamp + "pointer at 1,2", stamp + "key code=10 pressed=true pid=88"]
        return lines + [f"{stamp}scroll pid=88 wid={wid} x=0 y={y} phase={phase}" for y, phase in events]

    def right(lines, wid=106, **device):
        return delivered(lines, 88, wid, **device)[0]

    wheel = scrolls((1, "None"), (7, "None"))
    assert delivered(wheel, 88, 106, notches=2) == (
        True, "events=2 points=0,8 phases=None expected=2 events, over 2 points")
    assert right(scrolls((-1, "None"), (-7, "None")), notches=-2)
    assert not right(wheel, notches=-2)
    assert not right(wheel, notches=1) and not right(wheel, notches=3)
    assert not right(wheel, wid=107, notches=2)
    # No acceleration, a phase, another window as well, and one that was for nobody.
    assert not right(scrolls((1, "None"), (1, "None")), notches=2)
    assert not right(scrolls((1, "None"), (7, "Changed")), notches=2)
    assert delivered(wheel[:-1] + scrolls((7, "None"), wid=9), 88, 106, notches=2) == (
        False, "events=2 points=0,8 phases=None others=88/9 expected=2 events, over 2 points")
    assert delivered(wheel + [stamp + "scroll without a target x=0 y=9 phase=None"], 88, 106, notches=2) == (
        False, "events=2 points=0,8 phases=None without_target=1 expected=2 events, over 2 points")
    assert delivered(scrolls(), 88, 106, notches=5) == (
        False, "events=0 points=0,0 phases=none expected=5 events, over 5 points")

    # 15 mm in steps of half a mm, of which the first three are kept.
    gesture = [(-6, "Began"), *[(-6, "Changed")] * 26, (0, "Ended")]
    assert delivered(scrolls(*gesture), 88, 106, millimetres=-15) == (
        True, "events=28 points=0,-162 phases=Began,Changed,Ended expected=one gesture, 131 to 184 points")
    for wrong in (gesture[:-1], gesture[1:], gesture * 2, gesture[:9] + gesture[-1:], [(-200, "Changed") if n == 1 else event
                  for n, event in enumerate(gesture)], [gesture[0], (-160, "Ended")], []):
        assert not right(scrolls(*wrong), millimetres=-15), wrong
    assert not right(scrolls(*gesture), millimetres=15)
    assert not right(scrolls(*gesture), notches=-28)
    print("scroll tests passed")


def main():
    if sys.argv[1:] == ["--self-test"]:
        self_test()
        return 0
    parser = argparse.ArgumentParser(description="see the header comment")
    sub = parser.add_subparsers(dest="command", required=True)
    pictures = sub.add_parser("moved")
    pictures.add_argument("width", type=int)
    pictures.add_argument("before")
    pictures.add_argument("after")
    log = sub.add_parser("delivered")
    log.add_argument("--from-line", type=int, default=1)
    log.add_argument("--pid", type=int, required=True)
    log.add_argument("--wid", type=int, required=True)
    device = log.add_mutually_exclusive_group(required=True)
    device.add_argument("--notches", type=int)
    device.add_argument("--fingers", type=float, metavar="MM")
    log.add_argument("log")
    args = parser.parse_args()
    try:
        if args.command == "moved":
            rows = []
            for path in (args.before, args.after):
                with open(path, "rb") as file:
                    rows.append(dark_rows(file.read(), args.width))
            distance = moved(*rows)
            print("unknown" if distance is None else distance)
            return int(distance is None)
        with open(args.log, encoding="utf-8", errors="replace") as file:
            lines = file.readlines()[max(0, args.from_line - 1):]
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        return 2
    right, summary = delivered(lines, args.pid, args.wid, args.notches, args.fingers)
    print(summary)
    return int(not right)


if __name__ == "__main__":
    sys.exit(main())
