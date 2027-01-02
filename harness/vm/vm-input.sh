#!/bin/sh
# Types, presses keys, and moves, clicks and drags with the mouse in the selected development VM through QEMU's QMP ($VM_DIR/qmp.sock). It
# goes through the virtual keyboard and pointing device, so it also reaches loginwindow (injected CGEventPost input does
# not) and apps get the events of real hardware. Host (Mac) side.
#
#   harness/vm/vm-input.sh [--vm NAME] type TEXT          type TEXT with a US layout (shift for capitals and shifted symbols)
#   harness/vm/vm-input.sh [--vm NAME] key QCODE[+QCODE...]...   press each chord in turn, e.g. key ctrl+alt+delete ret
#   harness/vm/vm-input.sh [--vm NAME] wheel X,Y DIRECTION[*COUNT][@GAP_MS]...   turn the wheel, e.g. wheel 380,130 'down*3@400' up
#   harness/vm/vm-input.sh [--vm NAME] pointer STEP...   move, press and drag, e.g. pointer 300,200 down 500,400@600 up
#   harness/vm/vm-input.sh --vm bigsur unlock             wake and unlock the Big Sur guest's screen (bigsur only)
#
# Keys are paced (hold 50 ms, 40 ms apart). `type` prints only the length of the text. `wheel` puts the pointer at X,Y
# (guest screen points on a 1280x800 display; needs an absolute pointing device, such as usb-tablet), then sends COUNT
# notches (default 1) GAP_MS apart (default 200) for each argument, 300 ms between arguments. DIRECTION is up, down, left
# or right. It prints "<ms since the epoch> wheel <argument> at X,Y" (host clock) as each argument's first notch goes out.
# `pointer` does its steps one after the other: X,Y puts the pointer there at once, X,Y@MS moves it there in a straight
# line within MS milliseconds (a place every 16 ms), `down` and `up` press and release the left button, `wait@MS` waits,
# and +QCODE and -QCODE hold and release a key (+meta_l for Command). It prints "<ms since the epoch> pointer <step>" as
# each step starts, and lets go of the button and the keys at the end, also after an error.
# `unlock` asks the guest over SSH (`ioreg -n Root -d1 -a`: IOConsoleUsers CGSSessionScreenIsLocked, and a running
# ScreenSaverEngine), prints "not locked" and exits 0 when there is nothing to do, else wakes the display (shift), waits
# 1.5 s, types the password (SUGARPLUM_HARNESS_BIGSUR_VM_PASSWORD from the environment or .env; never printed, logged or
# put on a command line), presses ret and polls up to 10 s; exit 0 once unlocked, 1 otherwise. No `set -x` here.
here=$(cd "$(dirname "$0")" && pwd)
. "$here/vm-env.sh"
vm_args "$@"; shift "$VM_SHIFT"
[ $# -ge 1 ] || vm_die 'usage: vm-input.sh [--vm NAME] type TEXT | key QCODE[+QCODE...]... | wheel X,Y DIRECTION[*COUNT][@GAP_MS]... | pointer STEP... | unlock'
cmd=$1; shift
vm_load
vm_load_dir
vm_is_running || vm_die "the $VM_NAME VM is not running ($VM_DIR/qemu.pid)"

# input_py MODE [ARGS...]: MODE type (text on stdin), chords (ARGS are chords), wheel (ARGS are X,Y and the turns) or
# pointer (ARGS are its steps). One QMP connection for all events.
input_py() {
  python3 -I -c '
import json, re, socket, sys, time
mode = sys.argv[2]
plain = {c: c for c in "abcdefghijklmnopqrstuvwxyz0123456789"}
plain.update({" ": "spc", "\n": "ret", "\t": "tab", "-": "minus", "=": "equal", "[": "bracket_left", "]": "bracket_right",
              "\\": "backslash", ";": "semicolon", "\x27": "apostrophe", "`": "grave_accent", ",": "comma", ".": "dot", "/": "slash"})
shifted = {"!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", "_": "minus",
           "+": "equal", "{": "bracket_left", "}": "bracket_right", "|": "backslash", ":": "semicolon", "\"": "apostrophe",
           "~": "grave_accent", "<": "comma", ">": "dot", "?": "slash"}
chords = []
turns = []
steps = []
width, height = 1280, 800
if mode == "type":
    text = sys.stdin.read()
    for ch in text:
        if ch in plain:
            chords.append([plain[ch]])
        elif ch in shifted:
            chords.append(["shift", shifted[ch]])
        elif ch.isalpha() and ch.lower() in plain and ch.isascii():
            chords.append(["shift", ch.lower()])
        else:
            sys.exit("vm-input: no US key for character %r" % ch)
    print("typing %d characters" % len(text))
elif mode == "wheel":
    point = re.fullmatch(r"([0-9]{1,4}),([0-9]{1,4})", sys.argv[3])
    if not point or int(point[1]) >= width or int(point[2]) >= height:
        sys.exit("vm-input: bad point %r (X,Y inside %dx%d)" % (sys.argv[3], width, height))
    for arg in sys.argv[4:]:
        turn = re.fullmatch(r"(up|down|left|right)(?:\*([1-9][0-9]?))?(?:@([0-9]{1,4}))?", arg)
        if not turn:
            sys.exit("vm-input: bad wheel argument %r (DIRECTION[*COUNT][@GAP_MS], COUNT 1-99, GAP_MS 0-9999)" % arg)
        turns.append((arg, "wheel-" + turn[1], int(turn[2] or 1), int(turn[3] or 200) / 1000))
elif mode == "pointer":
    for arg in sys.argv[3:]:
        step = re.fullmatch(r"([0-9]{1,4}),([0-9]{1,4})(?:@([0-9]{1,5}))?|(down|up)|wait@([0-9]{1,5})|([+-])([a-z0-9_]+)", arg)
        if not step or step[1] and (int(step[1]) >= width or int(step[2]) >= height):
            sys.exit("vm-input: bad pointer step %r (X,Y[@MS] inside %dx%d, down, up, wait@MS, +QCODE or -QCODE)" % (arg, width, height))
        steps.append((arg, step))
else:
    chords = [c.split("+") for c in sys.argv[3:]]
s = socket.socket(socket.AF_UNIX)
s.settimeout(10)
s.connect(sys.argv[1] + "/qmp.sock")
f = s.makefile("rw")
def send(cmd, args=None):
    req = {"execute": cmd}
    if args:
        req["arguments"] = args
    f.write(json.dumps(req) + "\n")
    f.flush()
    while True:
        line = f.readline()
        if not line:
            sys.exit("qmp: connection closed")
        msg = json.loads(line)
        if "return" in msg:
            return
        if "error" in msg:
            sys.exit("qmp: " + str(msg["error"]))
f.readline()
send("qmp_capabilities")
for chord in chords:
    send("send-key", {"keys": [{"type": "qcode", "data": k} for k in chord], "hold-time": 50})
    time.sleep(0.04)
def axis(name, value, size):
    # 0..32767 covers the whole width or height; rounded up, so that a guest that rounds down gets the same point
    return {"type": "abs", "data": {"axis": name, "value": -(-value * 32767 // size)}}
def move(x, y):
    send("input-send-event", {"events": [axis("x", x, width), axis("y", y, height)]})
def press(what, down):
    send("input-send-event", {"events": [{"type": what[0], "data": {what[1]: what[2], "down": down}}]})
def key(name):
    return ("key", "key", {"type": "qcode", "data": name})
if turns:
    move(int(point[1]), int(point[2]))
for arg, button, count, gap in turns:
    time.sleep(0.3)
    start = time.time()
    print("%d wheel %s at %s" % (start * 1000, arg, point[0]), flush=True)
    for i in range(count):
        time.sleep(max(0, start + i * gap - time.time()))
        for down in (True, False):
            press(("btn", "button", button), down)
left = ("btn", "button", "left")
held = []
at = None
try:
    for arg, step in steps:
        start = time.time()
        print("%d pointer %s" % (start * 1000, arg), flush=True)
        if step[1]:
            to = (int(step[1]), int(step[2]))
            places = int(step[3] or 0) // 16 if at else 0
            for i in range(1, places):
                move(*(a + (b - a) * i // places for a, b in zip(at, to)))
                time.sleep(max(0, start + i * 0.016 - time.time()))
            move(*to)
            at = to
        elif step[5]:
            time.sleep(int(step[5]) / 1000)
        else:
            what = left if step[4] else key(step[7])
            down = step[4] == "down" or step[6] == "+"
            press(what, down)
            held = [h for h in held if h != what] + [what] * down
        time.sleep(0.03)
finally:
    for what in reversed(held):
        press(what, False)
' "$VM_DIR" "$@"
}

# guest_state: prints ok, saver or locked.
guest_state() {
  "$here/vm-ssh.sh" --vm "$VM_NAME" 'if ioreg -n Root -d1 -a | python3 -c "
import plistlib, sys
def walk(o):
    if isinstance(o, dict):
        for u in o.get(\"IOConsoleUsers\", []) or []:
            if u.get(\"CGSSessionScreenIsLocked\"):
                return True
        return any(walk(v) for v in o.values())
    if isinstance(o, list):
        return any(walk(v) for v in o)
    return False
sys.exit(0 if walk(plistlib.loads(sys.stdin.buffer.read())) else 1)
"; then echo locked; elif pgrep -x ScreenSaverEngine >/dev/null; then echo saver; else echo ok; fi' 2>/dev/null
}

case $cmd in
  type)
    [ $# -ge 1 ] || vm_die 'type needs TEXT'
    printf '%s' "$*" | input_py type
    ;;
  key)
    [ $# -ge 1 ] || vm_die 'key needs at least one QCODE[+QCODE...]'
    input_py chords "$@"
    ;;
  wheel)
    [ $# -ge 2 ] || vm_die 'wheel needs X,Y and at least one DIRECTION[*COUNT][@GAP_MS]'
    input_py wheel "$@"
    ;;
  pointer)
    [ $# -ge 1 ] || vm_die 'pointer needs at least one step: X,Y[@MS], down, up, wait@MS, +QCODE or -QCODE'
    input_py pointer "$@"
    ;;
  unlock)
    vm_require bigsur
    state=$(guest_state) || vm_die "cannot ask the guest for its lock state over SSH"
    if [ "$state" = ok ]; then echo "not locked"; exit 0; fi
    echo "guest state: $state; waking"
    input_py chords shift
    sleep 1.5
    state=$(guest_state) || state=locked
    if [ "$state" = locked ]; then
      echo "locked; typing the password"
      printf '%s' "$VM_PASSWORD" | input_py type >/dev/null
      sleep 0.3
      input_py chords ret
    fi
    i=0
    while [ $i -lt 10 ]; do
      sleep 1
      state=$(guest_state) || state=locked
      if [ "$state" = ok ]; then echo "unlocked"; exit 0; fi
      i=$((i + 1))
    done
    echo "vm-input: still $state after 10 s" >&2
    exit 1
    ;;
  *) vm_die "unknown command $cmd (type, key, wheel, pointer, unlock)" ;;
esac
