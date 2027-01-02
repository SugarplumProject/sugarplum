#!/usr/bin/env bash
# Offline tests (no VM, no Darling) of sugarplum-vm-wallpaper.sh, which checks the desktop picture in `just vm-test dock-launch` and
# `desktop-session`, with made-up screenshots: ImageMagick is a stand-in that gives the color of a place.
#  1. the picture passes at both scales, also if its colors are a little off. Plain blue, black, one wrong place and a place without
#     pixels fail;
#  2. a picture that comes late passes, and one that never comes fails in the end;
#  3. an empty or missing database of desktop pictures fails, and so does a run in which Dock could not open it.
# Needs Bash 5.
set -Eeuo pipefail
((BASH_VERSINFO[0] >= 5)) || { echo "FAIL: needs Bash 5 (this is $BASH_VERSION); run it from the dev shell" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
fail() { echo "FAIL: $*" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# shellcheck disable=SC2034 # read by what is sourced
logs=$tmp sock=unused DPREFIX=$tmp/prefix
# shellcheck source=harness/tests/sugarplum-vm-wallpaper.sh
source "$here/sugarplum-vm-wallpaper.sh"

# A screenshot here is a file with its width, and then the color of each place as `X+Y R G B` in pixels, or `all R G B`.
timeout() { shift; "$@"; }
identify() { head -1 "${*: -1}"; }
convert() { # PNG -crop WxH+X+Y ...
    local color
    [[ ${*:2} =~ ^-crop\ (20x20|40x40)\+[0-9]+\+[0-9]+\ \+repage\ -scale\ 1x1!\ -depth\ 8\ rgb:-$ ]] || fail "convert ${*:2}"
    read -ra color < <(awk -v at="${3#*+}" '$1 == at || $1 == "all" { print $2, $3, $4; exit }' "$1") || return 0
    # shellcheck disable=SC2059 # three numbers, as bytes
    printf "$(printf '\\x%02x' "${color[@]}")"
}
picture() { # FILE SCALE OFFSET: the right picture, with every color OFFSET away
    local place x y r g b
    echo "$((1280 * $2))" > "$1"
    for place in "${wallpaper_places[@]}"; do
        read -r x y r g b <<< "$place"
        echo "$(((x - 10) * $2))+$(((y - 10) * $2)) $((r > 127 ? r - $3 : r + $3)) $((g > 127 ? g - $3 : g + $3)) $((b > 127 ? b - $3 : b + $3))" >> "$1"
    done
}

# --- 1. the colors ----------------------------------------------------------------------------------------------------
for scale in 1 2; do
    for offset in 0 "$wallpaper_tolerance"; do
        picture "$tmp/good" "$scale" "$offset"
        wallpaper_colors "$tmp/good" > "$tmp/out" || fail "the picture at scale $scale, $offset off: $(cat "$tmp/out")"
    done
    picture "$tmp/off" "$scale" "$((wallpaper_tolerance + 1))"
    if wallpaper_colors "$tmp/off" > "$tmp/out"; then fail "colors that are too far off passed at scale $scale"; fi
    [[ $(wc -l < "$tmp/out") -eq ${#wallpaper_places[@]} ]] || fail "not every wrong place is named: $(cat "$tmp/out")"
done
for color in '81 126 185' '0 0 0' '128 128 128'; do
    printf '%s\n' 2560 "all $color" > "$tmp/plain"
    if wallpaper_colors "$tmp/plain" > /dev/null; then fail "a plain desktop ($color) passed"; fi
done
picture "$tmp/one" 1 0
sed -i.bak '3s/ .*/ 0 0 0/' "$tmp/one"
if wallpaper_colors "$tmp/one" > "$tmp/out"; then fail 'a picture with a black place passed'; fi
[[ $(cat "$tmp/out") == 'wallpaper at 70,310 is (0, 0, 0), not (238, 18, 91)' ]] || fail "one wrong place: $(cat "$tmp/out")"
head -3 "$tmp/good" > "$tmp/short"
if wallpaper_colors "$tmp/short" > /dev/null 2>&1; then fail 'a screenshot without pixels passed'; fi
echo 800 > "$tmp/small"
if wallpaper_colors "$tmp/small" > /dev/null 2>&1; then fail 'a screenshot of another size passed'; fi

# --- 2. the wait ------------------------------------------------------------------------------------------------------
sleep() { SECONDS=$((SECONDS + 5)); }
snaps=0
aqua_snap() { snaps=$((snaps + 1)); if ((snaps >= late)); then cp "$tmp/good" "$tmp/$2.png"; else cp "$tmp/plain" "$tmp/$2.png"; fi; }
late=3
check_wallpaper w > "$tmp/out" 2>&1 || fail "a late picture: $(cat "$tmp/out")"
[[ $snaps == 3 && $(cat "$tmp/out") == 'PASS the desktop shows the default wallpaper' ]] || fail "a late picture, after $snaps screenshots: $(cat "$tmp/out")"
late=1000
if check_wallpaper w > "$tmp/out" 2>&1; then fail 'a picture that never came passed'; fi
if ! grep -q '^FAIL .*w\.png$' "$tmp/out" || ! grep -q '^wallpaper at ' "$tmp/out"; then fail "a picture that never came: $(cat "$tmp/out")"; fi

# One screenshot that fails is not the end.
snaps=0
aqua_snap() { snaps=$((snaps + 1)); if ((snaps == 1)); then return 1; fi; cp "$tmp/good" "$tmp/$2.png"; }
check_wallpaper w > "$tmp/out" 2>&1 || fail "one failed screenshot: $(cat "$tmp/out")"
aqua_snap() { return 1; }
if check_wallpaper w > "$tmp/out" 2>&1; then fail 'the picture of an earlier screenshot passed'; fi
grep -q 'no new screenshot' "$tmp/out" || fail "no screenshot at all: $(cat "$tmp/out")"

# --- 3. the database --------------------------------------------------------------------------------------------------
if check_picture_database 2> /dev/null; then fail 'a missing database passed'; fi
database="$DPREFIX/Users/$(id -un)/Library/Application Support/Dock/desktoppicture.db"
mkdir -p "${database%/*}"
: > "$database"
if check_picture_database 2> /dev/null; then fail 'an empty database passed'; fi
printf 'SQLite format 3\0and more' > "$database"
check_picture_database > /dev/null || fail 'a database was refused'

mkdir "$tmp/run"
echo 'nothing wrong' > "$tmp/run/apple-db.stderr"
printf '%s\n' '[lsd (9)]: lsd starting with schema 1' '[Dock (20)]: Loaded LS database with sequence number 4' > "$tmp/run/db-trace.log"
bash "$here/sugarplum-vm-check-db.sh" "$tmp/run" > "$tmp/out" || fail "a good run: $(cat "$tmp/out")"
echo '[Dock (20)]: Unable to initialize new desktop picture database 10. (disk I/O error)' >> "$tmp/run/db-trace.log"
if bash "$here/sugarplum-vm-check-db.sh" "$tmp/run" > "$tmp/out"; then fail 'a run without a database of desktop pictures passed'; fi
grep -q 'picture_errors=1$' "$tmp/out" || fail "the run does not say why: $(cat "$tmp/out")"
echo 'PASS: wallpaper'
