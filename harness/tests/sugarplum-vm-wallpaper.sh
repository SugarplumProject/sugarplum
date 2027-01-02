#!/usr/bin/env bash
# Sourced by sugarplum-vm-dock-launch.sh, and through that by sugarplum-vm-desktop-test.sh: checks what Dock draws behind the windows.
# Requires $logs, $sock and aqua_snap from the runner, $DPREFIX, and ImageMagick's `convert` on the VM.
#   wallpaper_colors PNG    whether five places of a desktop screenshot have the colors of Big Sur's default picture. Prints each
#                           one that does not. The plain blue and the black of a picture that was not found or not decoded fail
#   check_wallpaper NAME    the same for the desktop now: takes the screenshot $logs/NAME.png again until it passes, for 20 seconds
#   check_picture_database  whether Dock keeps its choice of pictures: the database is a SQLite file that is not empty. It can be from an
#                           earlier run in the same prefix. `dock-launch` removes it first, so there Dock has just made it
# shellcheck disable=SC2154  # the names above come from the sourcing runner

# The middle of each place in points of a 1280x800 desktop, and its red, green and blue, which are from the picture, scaled to fill the
# desktop. No window of the tests, desktop icon or part of the Dock is there.
wallpaper_places=(
    '70 130 252 94 88'
    '70 310 238 18 91'
    '70 570 113 56 122'
    '1090 310 221 235 244'
    '1090 510 251 92 69'
)
# How far each of the three may be off, of 255: the display's color profile and the scaling move them a little.
wallpaper_tolerance=30

wallpaper_colors() { # PNG
    local png=$1 width scale place x y want_r want_g want_b r g b wrong=0
    width=$(timeout 5 identify -format '%w' "$png") || return 1
    [[ $width == 1280 || $width == 2560 ]] || { echo "Unexpected desktop width $width" >&2; return 1; }
    scale=$((width / 1280))
    for place in "${wallpaper_places[@]}"; do
        read -r x y want_r want_g want_b <<< "$place"
        read -r r g b < <(timeout 5 convert "$png" -crop "$((20 * scale))x$((20 * scale))+$(((x - 10) * scale))+$(((y - 10) * scale))" \
            +repage -scale '1x1!' -depth 8 rgb:- | od -An -tu1) || true
        if [[ ! $b =~ ^[0-9]+$ ]]; then echo "no pixels at $x,$y of $png" >&2; return 1; fi
        if ((r - want_r > wallpaper_tolerance || want_r - r > wallpaper_tolerance || g - want_g > wallpaper_tolerance ||
            want_g - g > wallpaper_tolerance || b - want_b > wallpaper_tolerance || want_b - b > wallpaper_tolerance)); then
            echo "wallpaper at $x,$y is ($r, $g, $b), not ($want_r, $want_g, $want_b)"
            wrong=1
        fi
    done
    return "$wrong"
}

check_wallpaper() { # NAME
    local name=$1 deadline=$((SECONDS + 20)) report
    while true; do
        if ! aqua_snap "$sock" "$name" 10; then
            report='there is no new screenshot'
        elif report=$(wallpaper_colors "$logs/$name.png"); then
            echo 'PASS the desktop shows the default wallpaper'
            return 0
        fi
        if ((SECONDS >= deadline)); then break; fi
        sleep 2
    done
    printf 'FAIL the desktop does not show the default wallpaper, see %s.png\n%s\n' "$name" "$report" >&2
    return 1
}

check_picture_database() {
    local file
    file="$DPREFIX/Users/$(id -un)/Library/Application Support/Dock/desktoppicture.db"
    if [[ $(head -c 15 "$file" 2> /dev/null | tr -d '\0') != 'SQLite format 3' ]]; then
        echo "FAIL Dock's database of desktop pictures is missing or empty: $file" >&2
        return 1
    fi
    echo "PASS Dock's database of desktop pictures has content"
}
