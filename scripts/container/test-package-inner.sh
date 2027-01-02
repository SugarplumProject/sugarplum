#!/usr/bin/env bash
# The steps of scripts/test-package-install.sh, as root in a container that is thrown away afterwards. /test has the names of the
# libraries (`name file` lines) and of the packages that ours depends on.
# shellcheck disable=SC2015,SC2016 # `a && b || fail` is meant so; the stand-in expands its own variables
set -Eeuo pipefail
trap 'echo "FAILED at line $LINENO" >&2' ERR
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8
name=sugarplum-desktop
fail() { echo "FAILED: $*" >&2; tail -n 30 /tmp/out >&2; exit 1; }
step() { echo "--- $*"; }
# apt's output is only shown if something is not as it should be.
apt_does() { apt-get -y --no-install-recommends "$@" > /tmp/out 2>&1; }
# `sugarplum` breaks its lines.
said() { tr -s ' \n' ' ' < /tmp/out | grep -qF -- "$1"; }
state() { dpkg-query -W -f '${Status} ${Version}' "$name" 2>/dev/null || true; }
is_installed() { [[ $(state) == "install ok installed $1" ]] || fail "$2: the package is '$(state)', not installed as $1"; }
# In place of systemd, which does not run here: it says what is in /tmp/service. `sugarplum` looks in /usr/sbin first.
stand_in() {
    printf '#!/bin/sh\necho "$*" >> /tmp/systemctl\n[ "$1" != show ] || cat /tmp/service\n' > /usr/sbin/systemctl
    chmod 755 /usr/sbin/systemctl
    echo inactive > /tmp/service
}

apt-get update -qq > /tmp/out 2>&1
version=$(dpkg-deb -f /package.deb Version)
next="$version+next"
dpkg --compare-versions "$version" lt "$next"
dpkg-deb -R /package.deb /tmp/next
sed -i "s/^Version: .*/Version: $next/" /tmp/next/DEBIAN/control
dpkg-deb -Znone -b /tmp/next /tmp/next.deb > /dev/null
rm -rf /tmp/next

step 'install'
apt_does install /package.deb || fail 'apt does not install it'
is_installed "$version" 'after the install'
said "Run 'sugarplum setup'" || fail 'it does not say how to go on'
getent passwd sugarplum-setup > /dev/null || fail 'there is no user sugarplum-setup'
dpkg -L "$name" | while read -r path; do [[ -d $path ]] || echo "$path"; done > /tmp/files
dpkg --verify "$name" || fail 'its files are not as they were packed'
if xargs -d '\n' stat -c '%U:%G %a %n' < /tmp/files | grep -vE '^root:root (644|755) '; then fail 'a file has another owner or mode'; fi
systemd-analyze verify /usr/lib/systemd/system/sugarplum-setup.service > /tmp/out 2>&1 || fail 'the unit is wrong'

step 'what it needs'
mkdir /tmp/darling
zstd -dcq /usr/lib/sugarplum/payload/darling/darling.tar.zst | tar -xf - -C /tmp/darling
python3 -I - /tmp/darling /usr/lib/sugarplum/payload/bin << 'PYTHON' > /tmp/elf
import os, sys
print("/usr/bin/sugarplum")
for top, _, names in (step for folder in sys.argv[1:] for step in os.walk(folder)):
    for path in (os.path.join(top, name) for name in names):
        if os.path.isfile(path) and not os.path.islink(path) and open(path, "rb").read(4) == b"\x7fELF":
            print(path)
PYTHON
[[ $(wc -l < /tmp/elf) -ge 10 ]] || fail 'there are fewer Linux programs than there should be'
while read -r file; do
    ldd "$file" > /tmp/out 2>&1 || fail "ldd $file"
    if said 'not found'; then fail "$file lacks a library"; fi
done < /tmp/elf
# Names that Debian does not have to have. Everything else has to load, and to come from a package that ours names.
python3 -I - /test/libraries /test/depends << 'PYTHON'
import collections, ctypes, os, re, subprocess, sys
OPTIONAL = [
    (r"libavcodec\.so\.6[023]|libavformat\.so\.6[023]|libavutil\.so\.(58|60|61)|libswresample\.so\.[467]|libswscale\.so\.([79]|10)",
     "another version of FFmpeg, of which mldr takes what there is"),
    (r"libjpeg\.so\.8", "the other version of libjpeg"),
    (r"lib(LLVM-19|LLVM|EGL|GLESv1_CM|GLESv2|OpenCL|dbus-1)\.so", "tried if the name with a version is not there, or before it"),
    (r"libGLESv1_CM\.so\.1", "OpenGL ES 1, for apps of iOS"),
    (r"libnvidia-ml\.so\.1", "comes with the driver of NVIDIA"),
    (r"libsane\.so\.1", "scanners"),
    (r"libdarling-(heif|m68k)\.so", "a part of Darling that is not built"),
    (r"libdarling-(svg|sane|pwclient)\.so", "Darling's own, which it opens by its path"),
    (r"lib(gs2|ntlm)\.so", "a Mach-O file of Darling's, with a name like that"),
    (r"libc\.so\.1", "a text about Solaris in plockstat"),
]
WINIT = r"lib(X11|X11-xcb|Xcursor|Xfixes|Xi|Xinerama|Xrandr|Xrender|Xss|Xt|Xxf86vm|xcb|xkbcommon|xkbcommon-x11|wayland-client|wayland-egl|wayland-cursor|GL|EGL|GLESv2)\.so(\.\d+)?"
users = collections.defaultdict(list)
for line in open(sys.argv[1]):
    library, user = line.rstrip("\n").split(" ", 1)
    users[library].append(user)
depends = set(open(sys.argv[2]).read().split())
used, wrong, left_out = set(), [], collections.Counter()
for library, by in sorted(users.items()):
    if any(re.fullmatch(pattern, library) for pattern, _ in OPTIONAL):
        left_out[next(why for pattern, why in OPTIONAL if re.fullmatch(pattern, library))] += 1
        continue
    # The compositor can also draw into a window of another desktop, which only developers do.
    if all(user.endswith("bin/sugarplum-windowserver") for user in by) and re.fullmatch(WINIT, library):
        left_out["the compositor in a window of another desktop"] += 1
        continue
    try:
        ctypes.CDLL(library)
    except OSError as error:
        wrong.append(f"{library} does not load: {error}, for {by[0]}")
        continue
    path = next(line.split()[-1] for line in open("/proc/self/maps") if os.path.basename(line.split()[-1]).startswith(library)
                or os.path.basename(os.path.realpath(f"/usr/lib/x86_64-linux-gnu/{library}")) == os.path.basename(line.split()[-1]))
    owner = subprocess.run(["dpkg", "-S", path], capture_output=True, text=True).stdout.split(":")[0]
    used.add(owner)
    if owner not in depends:
        wrong.append(f"{library} is of {owner}, which packaging/debian/depends does not have, for {by[0]}")
for package in sorted(depends - used):
    if package.startswith("lib") and package != "libpam-systemd":
        wrong.append(f"nothing needs {package}")
print(f"{len(users) - sum(left_out.values())} libraries load, from {len(used)} packages; left out:")
for why, count in left_out.items():
    print(f"  {count}: {why}")
sys.exit("\n".join(["FAILED:", *wrong]) if wrong else 0)
PYTHON
for program in awk bash cmp flock install pgrep ps python3 setpriv sync systemctl systemd-run systemd-sysusers tar timeout zstd; do
    command -v "$program" > /dev/null || fail "there is no $program"
done
mkdir /tmp/x /tmp/y && mv --exchange -T /tmp/x /tmp/y
python3 -I /usr/lib/sugarplum/payload/runtime/image.py --help > /tmp/out 2>&1 || fail 'image.py does not start'
rm -rf /tmp/darling

step 'the command'
sugarplum --version > /tmp/out && said 'sugarplum 0' || fail '--version'
sugarplum --help > /tmp/out && said uninstall || fail '--help'
stand_in
status=0
sugarplum doctor > /tmp/out 2>&1 || status=$?
[[ $status == 1 ]] && said 'sugarplum setup' || fail "doctor ended with $status"
cat /tmp/out

step 'the scripts of the package can run again'
for _ in 1 2; do
    sh "/var/lib/dpkg/info/$name.postinst" configure > /tmp/out 2>&1 && said "Run 'sugarplum setup'" || fail 'postinst'
    sh "/var/lib/dpkg/info/$name.prerm" remove > /tmp/out 2>&1 || fail 'prerm remove, with nothing set up'
    sh "/var/lib/dpkg/info/$name.prerm" upgrade "$next" > /tmp/out 2>&1 || fail 'prerm upgrade'
done
rm /usr/sbin/systemctl
apt_does install --reinstall /package.deb || fail 'apt does not install it again'
is_installed "$version" 'after installing it again'

step 'no change while a setup runs'
refused() { # WHAT APT-ARGUMENTS...
    if apt_does "${@:2}"; then fail "$1: apt did it"; fi
    is_installed "$version" "$1"
    dpkg --verify "$name" || fail "$1: its files were changed"
    said "${reason:-A setup of Sugarplum is running}" || fail "$1: it does not say why"
}
mkdir -p /run/sugarplum/setup
flock /run/sugarplum/setup/lock sleep infinity &
while flock -n /run/sugarplum/setup/lock true; do sleep .1; done
refused 'an upgrade during a setup' install /tmp/next.deb
refused 'a removal during a setup' remove "$name"
refused 'installing it again during a setup' install --reinstall /package.deb
pkill -x sleep
wait
# The same if only systemd knows of it.
stand_in
mkdir -p /run/systemd/system
echo activating > /tmp/service
refused 'an upgrade during a setup that systemd knows of' install /tmp/next.deb
refused 'a removal during a setup that systemd knows of' remove "$name"
echo inactive > /tmp/service

step 'upgrade'
# As after a setup. The parts that a removal looks at are the real ones.
mkdir -p /opt/sugarplum/apple/20G1443 /opt/sugarplum/images /opt/sugarplum/versions /etc/sugarplum /etc/sddm.conf.d /usr/local/share/wayland-sessions
cp -a /usr/lib/sugarplum/payload /opt/sugarplum/versions/0123456789ab
ln -s versions/0123456789ab /opt/sugarplum/payload
touch /opt/sugarplum/lock /etc/sugarplum/dsmos-key /etc/sddm.conf.d/sugarplum.conf /usr/local/share/wayland-sessions/sugarplum.desktop
cp /usr/lib/sugarplum/payload/runtime/session/sugarplum-session.sh /usr/local/bin/sugarplum-session
useradd -m carol
mkdir -p /home/carol/.local/share/sugarplum/prefix
echo hers > /home/carol/.local/share/sugarplum/prefix/file
rm -f /tmp/systemctl
apt_does install /tmp/next.deb || fail 'apt does not upgrade it'
version=$next
is_installed "$version" 'after the upgrade'
said "Run 'sugarplum update'" || fail 'it does not say how to go on after an upgrade'
grep -qx daemon-reload /tmp/systemctl || fail 'systemd was not told of the new unit'
[[ -e /opt/sugarplum/payload/runtime/install.sh ]] || fail 'the upgrade touched what is installed'

step 'no removal during a session'
# Its launcher is what the removal looks for, and the lock that every session has.
printf 'sleep infinity\n' > /usr/local/bin/sugarplum-session
bash /usr/local/bin/sugarplum-session &
session=$!
reason='a Sugarplum session is running'
refused 'a removal during a session' remove "$name"
sed -n '/^Removing/,/^dpkg/p' /tmp/out
pkill -x sleep
wait "$session" || true
flock -s /opt/sugarplum/lock sleep infinity &
while flock -n /opt/sugarplum/lock true; do sleep .1; done
reason='session'
refused 'a removal while a session has the lock' remove "$name"
pkill -x sleep
wait
for path in /opt/sugarplum/payload/runtime/install.sh /etc/sugarplum/dsmos-key /usr/local/bin/sugarplum-session; do
    [[ -e $path ]] || fail "$path was removed"
done

step 'removal'
apt_does remove "$name" || fail 'apt does not remove it'
[[ -z $(state) || $(state) == *'config-files'* || $(state) == *not-installed* ]] || fail "after the removal the package is '$(state)'"
for path in /opt/sugarplum /etc/sugarplum /etc/sddm.conf.d/sugarplum.conf /usr/local/bin/sugarplum-session /usr/local/share/wayland-sessions/sugarplum.desktop; do
    [[ ! -e $path ]] || fail "$path is still there"
done
[[ $(cat /home/carol/.local/share/sugarplum/prefix/file) == hers ]] || fail 'a file in a home is gone'
getent passwd sugarplum-setup > /dev/null || fail 'the user sugarplum-setup is gone'

step 'purge, without a setup and without systemd'
rm -rf /run/systemd/system /usr/sbin/systemctl
apt_does install /package.deb || fail 'apt does not install it after a removal'
apt_does purge "$name" || fail 'apt does not purge it'
while read -r path; do [[ ! -e $path && ! -L $path ]] || fail "$path is still there"; done < /tmp/files
left=$(find / -xdev \( -path /proc -o -path /sys -o -path /test -o -path /tmp -o -path /home/carol -o -path /run/sugarplum \) -prune -o -iname '*sugarplum*' -print)
[[ -z $left ]] || fail "still there: $left"
