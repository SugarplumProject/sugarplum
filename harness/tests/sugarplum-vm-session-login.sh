#!/usr/bin/env bash
# Sourced by sugarplum-vm-sddm-session.sh for its mode login, in a shell of its own. It drives the session only from outside, with
# the keyboard, the mouse, the compositor's screenshots and its log, so the session can be that of a user who cannot read our
# files. The runner supplies $stage, $payload, $logs, $sock, $ws_logdir, as_user and its functions.
#   login_test   waits for the windows of Dock and Finder, clicks Calculator in the Dock, types 2+3= and checks the pixels: the
#                menu bar has to be Calculator's and its display has to show 5. Leaves desktop.png and calculator.png in $logs
#   still_there  checks the same pixels again, after another user was logged in too
# With SUGARPLUM_HARNESS_SESSION_BESIDE_OF, login_test ends with the checks of sugarplum-vm-two-sessions.sh.
# shellcheck disable=SC2154,SC2034
# shellcheck source=harness/tests/sugarplum-vm-dock-launch.sh
source "$stage/sugarplum-vm-dock-launch.sh"
# shellcheck source=harness/tests/sugarplum-vm-menus.sh
source "$stage/sugarplum-vm-menus.sh"
# In both of two sessions at once.
calculator_by_render_server=${SUGARPLUM_HARNESS_SESSION_BESIDE:+1}${SUGARPLUM_HARNESS_SESSION_BESIDE_OF:+1}

session_log() { "${as_user[@]}" cat "$ws_logdir/wayland.log"; }
# The place of the last window of this size that was drawn after a line of the log, as `X Y`. Fails if there is none.
drawn_at() { # WIDTHxHEIGHT FIRST_LINE
    local place
    place=$(session_log | tail -n "+$2" | sed -nE "s/.*window flushed .*pos=\\((-?[0-9]+),(-?[0-9]+)\\) size=$1( .*)?\$/\\1 \\2/p" | tail -1)
    [[ -n $place ]] && echo "$place"
}
login_test() {
    local first tile x y display_region
    wait_for "Dock's window" 120 session_has wayland.log 'window level set .*level=20' || return 1
    # Finder's alert, over an empty desktop.
    wait_for "Finder's window" 60 drawn_at 260x284 1 || return 1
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
    aqua_input 12 keys 3 -3 42 13 -13 -42 4 -4 13 -13 || return 1
    sleep 1.5
    snap calculator || return 1
    save_window_list calculator || true
    read -r x y < <(drawn_at 232x321 "$first") || return 1
    display_region="52x42+$((x + 175))+$((y + 30))"
    check_menu_frame calculator || return 1
    # With SUGARPLUM_HARNESS_PIXEL_REPORT=1 it only counts them.
    ((pixel_mismatches == 0)) || return 1
    log "LOGIN user=$session_user: Dock and Finder are up, and Calculator, started from the Dock, shows 5"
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
    log "LOGIN user=$session_user: the session is as it was before the other one"
}
