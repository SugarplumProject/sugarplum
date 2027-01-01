# shellcheck shell=bash
# An uninstall with several versions that is killed at each step (6 and 12 in test-install.sh), also while `rm` is at work: half of what it was
# given is gone then. No version may be left that seems complete and is not, as an install would use it again.
# shellcheck disable=SC2034,SC2154 # from setup.sh, which uses what is set here
plain=1
make_named
# shellcheck source=harness/tests/install/older.sh
source "$here/install/older.sh"
copy_root "$tmp/start-named" "$tmp/start-older"
as_older
# `rm` loses half of the files of each folder, but of a payload none of those that it is known by.
cat > "$tmp/cut" <<'EOF'
case $program in mv | rm) ;; *) program= ;; esac
if [[ -n $program ]]; then
    count=0
    if [[ -e $tmp/count ]]; then count=$(< "$tmp/count"); fi
    echo $((++count)) > "$tmp/count"
    if ((count == at)); then
        if [[ $program == rm ]]; then
            for path; do
                if [[ -d $path && ! -L $path ]]; then
                    find "$path" -type f ! -name image-id ! -path '*/runtime/*' ! -path '*/bin/*' ! -name darling.tar.zst | LC_ALL=C sort |
                        awk 'NR % 2' | while IFS= read -r file; do "$real_rm" -f -- "$file"; done
                fi
            done
        fi
        echo "$program ${*##*/}" > "$tmp/cut.txt"
        kill -KILL "$(< "$tmp/pid")"
        exit 1
    fi
fi
program=${0##*/}
EOF
files_of() { (cd "$1" && find . -type f ! -name development ! -name name | LC_ALL=C sort); } # FOLDER
whole=$(files_of "$tmp/start-named/opt/sugarplum/payload/")
all_whole() { # WHAT: each version that seems complete has all its files, and so has a payload that is a folder
    local folder
    for folder in "$opt"/versions/* "$opt"/payload "$opt"/payload.previous; do
        [[ $folder =~ /([0-9a-f]{12}|payload(\.previous)?)$ && -d $folder && ! -L $folder && -s $folder/image-id ]] || continue
        [[ $(files_of "$folder") == "$whole" ]] || fail "$1: ${folder##*/} seems complete, but lacks $(comm -13 <(files_of "$folder") <(echo "$whole") | head -3 | xargs)"
    done
}
install_two() { installer install --payload "$payload" --apple "$apple" --key "$key" --root "$root" --name n-two; }
give two
for start in start-named start-older; do
    known=''
    for ((at = 1; ; at++)); do
        copy_root "$tmp/$start" "$tmp/state"
        rm -f "$tmp/count"
        { printf 'tmp=%q at=%q real_rm=%q\n' "$tmp" "$at" "$(type -P rm)"; cat "$tmp/cut"; } > "$tmp/at-any"
        uninstall
        rm "$tmp/at-any"
        if ((status == 0)); then break; fi
        cut="$start, an uninstall that is killed at step $at ($(cat "$tmp/cut.txt"))"
        ((status == 137)) || fail "$cut: status $status"
        all_whole "$cut"
        # Only what the next run removes has changed since the last time.
        traits=$(traits "$root")
        if [[ $traits == "$known" ]]; then continue; fi
        known=$traits
        copy_root "$tmp/state" "$tmp/more"
        uninstall
        ((status == 0)) && [[ ! -e $opt && $(last) == removed* ]] || fail "$cut, then again: status $status"
        copy_root "$tmp/state" "$tmp/more"
        install_two
        ((status == 0)) || fail "$cut, then an install: status $status"
        all_whole "$cut, then an install"
        [[ $(content payload) == two && $(< "$opt/payload/name") == n-two ]] && matches || fail "$cut, then an install: $(found_state)"
    done
    ((at > 10)) || fail "$start: an uninstall has only $at steps"
    echo "$start: an uninstall that is killed is ok at each of $((at - 1)) steps"
done
