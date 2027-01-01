# shellcheck shell=bash
# Sourced by old.sh and kills-old.sh: what an install.sh from before there were versions leaves.
# shellcheck disable=SC2154 # from setup.sh

# The payload and the one before are folders. Nothing in them has changed since.
as_older() {
    local link id
    for link in payload payload.previous; do
        id=$(version "$link")
        rm "$opt/$link"
        mv -T "$opt/versions/$id" "$opt/$link"
    done
    aside "$opt/versions"
}

# An install of the older script that was cut short: two was in use, one before it, and three is new. It had exchanged three with `payload`,
# then set `previous`, then `current`, and then exchanged what was in the place of three with `payload.previous`.
folder_of() { # CONTENT: its version in start-chosen
    local folder
    for folder in "$opt"/versions/*; do if [[ $(cat "$folder/bin/sugarplum-windowserver") == "$1" ]]; then echo "$folder"; fi; done
}
image_of() { echo "images/$(cat "$1/image-id")"; } # FOLDER
cut_older() { # STEPS
    local one two three link
    copy_root "$tmp/start-chosen" "$tmp/old"
    one=$(folder_of four) two=$(folder_of two) three=$(folder_of three)
    for link in payload payload.previous chosen; do aside "$opt/$link"; done
    ln -sfn "$(image_of "$two")" "$opt/current"
    ln -sfn "$(image_of "$one")" "$opt/previous"
    mv -T "$two" "$opt/payload"
    mv -T "$one" "$opt/payload.previous"
    mv -T "$three" "$opt/payload.new-abcdef"
    aside "$opt/versions"
    mv --exchange -T "$opt/payload" "$opt/payload.new-abcdef"
    if (($1 > 1)); then ln -sfn "$(image_of "$opt/payload.new-abcdef")" "$opt/previous"; fi
    if (($1 > 2)); then ln -sfn "$(image_of "$opt/payload")" "$opt/current"; fi
    if (($1 > 3)); then mv --exchange -T "$opt/payload.previous" "$opt/payload.new-abcdef"; fi
}
