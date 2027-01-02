#!/usr/bin/env bash
# Sourced by sugarplum-vm-sddm-session.sh for its mode login, in a shell of its own. It drives the session only from outside, with
# the keyboard, the mouse, the compositor's screenshots and its log, so the session can be that of a user who cannot read our
# files. The runner supplies $stage, $payload, $logs, $sock, $ws_logdir, as_user and its functions.
#   login_test   waits for the windows of Dock and Finder, for the clock, Control Center and Wi-Fi in the menu bar and for
#                SystemUIServer, clicks Calculator in the Dock, computes 2+3 and checks the pixels: the menu bar has to be
#                Calculator's and its display has to show 5. Leaves desktop.png and calculator.png in $logs
#   still_there  checks the same pixels and the two apps of the menu bar again, after another user was logged in too
# With SUGARPLUM_HARNESS_SESSION_BESIDE_OF, login_test ends with the checks of sugarplum-vm-two-sessions.sh.
# shellcheck disable=SC2154,SC2034
# shellcheck source=harness/tests/sugarplum-vm-dock-launch.sh
source "$stage/sugarplum-vm-dock-launch.sh"
# shellcheck source=harness/tests/sugarplum-vm-menus.sh
source "$stage/sugarplum-vm-menus.sh"

session_log() { "${as_user[@]}" cat "$ws_logdir/wayland.log"; }
# The place of the last window of this size that was drawn after a line of the log, as `X Y`. Fails if there is none.
drawn_at() { # WIDTHxHEIGHT FIRST_LINE
    local place
    place=$(session_log | tail -n "+$2" | sed -nE "s/.*window flushed .*pos=\\((-?[0-9]+),(-?[0-9]+)\\) size=$1( .*)?\$/\\1 \\2/p" | tail -1)
    [[ -n $place ]] && echo "$place"
}
# ControlCenter has all its items in the menu bar.
controlcenter_up() {
    local title item
    for title in Clock BentoBox WiFi; do
        item=$(session_log | sed -nE "s/.*window titled (pid=[0-9]+ wid=[0-9]+) title=\"$title\"$/\1/p" | tail -1)
        [[ -n $item ]] && session_has wayland.log "status frame $item x=-?[0-9]+ width=[1-9]" || return 1
    done
}
# ControlCenter and SystemUIServer still run, and never ended: desktop.sh would have started them again.
menu_bar_apps_run() {
    local name pid earlier
    for name in ControlCenter SystemUIServer; do
        pid=$(menu_bar_app "$name")
        [[ $pid =~ ^[0-9]+$ ]] || { log "$name does not run once: ${pid:-no process}"; return 1; }
    done
    earlier=$(earlier_starts) || return 1
    [[ -z $earlier ]] || { log "started again, see the logs in $(xargs <<< "$earlier")"; return 1; }
}
login_test() {
    local first tile x y display_region
    wait_for "Dock's window" 120 session_has wayland.log 'window level set .*level=20' || return 1
    # Finder's alert, over an empty desktop.
    wait_for "Finder's window" 60 drawn_at 260x284 1 || return 1
    wait_for 'the clock, Control Center and Wi-Fi' 90 controlcenter_up || return 1
    # It has no window without menu extras.
    wait_for SystemUIServer 60 session_has wayland.log 'Mach connection .* bundle=com\.apple\.systemuiserver( |$)' || return 1
    sleep 2
    snap desktop || return 1
    save_window_list desktop || true
    read -r x y < <(drawn_at 260x284 1) || return 1
    aqua_input 18 mouse "$ws_logdir/wayland.log" "640,$((y + 250))" || return 1
    sleep 1
    tile=$(find_calc_tile "$logs/desktop.png") || { log 'Calculator is not in the Dock'; return 1; }
    read -r _ x y <<< "$tile"
    first=$(($(session_log | wc -l) + 1))
    aqua_input 18 mouse --hover "$ws_logdir/wayland.log" "$x,$y" || return 1
    wait_for "Calculator's window" 90 drawn_at 232x321 "$first" || return 1
    sleep 1
    # On the keypad, because its digits and its plus are the same keys in every keyboard layout.
    aqua_input 12 keys 80 -80 78 -78 81 -81 28 -28 || return 1
    sleep 1.5
    snap calculator || return 1
    save_window_list calculator || true
    read -r x y < <(drawn_at 232x321 "$first") || return 1
    display_region="52x42+$((x + 175))+$((y + 30))"
    check_menu_frame calculator || return 1
    # With SUGARPLUM_HARNESS_PIXEL_REPORT=1 it only counts them.
    ((pixel_mismatches == 0)) || return 1
    menu_bar_apps_run || return 1
    log "LOGIN user=$session_user: Dock, Finder, ControlCenter and SystemUIServer are up, and Calculator, started from the Dock, shows 5"
    [[ -n ${SUGARPLUM_HARNESS_SESSION_BESIDE_OF:-} ]] || return 0
    # shellcheck source=harness/tests/sugarplum-vm-two-sessions.sh
    (source "$stage/sugarplum-vm-two-sessions.sh" && two_sessions_test)
}
# After another user's session on another VT: the same picture as at the end of login_test.
still_there() {
    local x y display_region
    mv "$logs/calculator.png" "$logs/calculator-before.png"
    snap calculator || return 1
    read -r x y < <(drawn_at 232x321 1) || return 1
    display_region="52x42+$((x + 175))+$((y + 30))"
    check_menu_frame calculator || return 1
    ((pixel_mismatches == 0)) || return 1
    menu_bar_apps_run || return 1
    log "LOGIN user=$session_user: the session is as it was before the other one"
}
