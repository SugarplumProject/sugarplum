#!/usr/bin/env bash
# Sourced: reads what Darling has written to one of its own logs, var/log/libtrace_messages.log or var/log/system.log in a prefix, since
# a moment. Darling gives a log that has grown too large, or at midnight, another name in the middle of a run: LOG becomes LOG.0, a little
# later LOG.0.gz, and those that were there become LOG.1.gz and so on. Before it is LOG.0 it can be LOG.T and the time for some minutes. So neither a size nor an inode says where a run started.
#   log_mark LOG          prints a mark for the end of LOG as it is now. Darling should be down
#   log_since LOG MARK    prints all that was written after that, the oldest first
# The mark is the size and the hash of the newest file that has something in it. That file is found again under any name.
# The files are only read. If the marked one is gone, only newer ones are left, and all of them are printed.

# LOG and the files it was before, the newest first.
log_files() { # LOG
    local file
    for file in "$1" $(printf '%s\n' "$1".* | sed -nE 's/.*\.(T[0-9]+)$/\1/p' | sort -r) \
        $(printf '%s\n' "$1".* | sed -nE 's/.*\.([0-9]+)(\.gz)?$/\1/p' | sort -nu); do
        if [[ $file != "$1" ]]; then file=$1.$file; fi
        # While it is compressed there are both, and the second one is not complete.
        if [[ -f $file ]]; then echo "$file"; elif [[ -f $file.gz ]]; then echo "$file.gz"; fi
    done
}
log_content() { if [[ $1 == *.gz ]]; then gzip -dc -- "$1"; else cat -- "$1"; fi; } # FILE
log_mark() { # LOG
    local file size
    while IFS= read -r file; do
        size=$(log_content "$file" | wc -c)
        if ((size)); then
            echo "$((size)) $(log_content "$file" | sha256sum | cut -d' ' -f1)"
            return 0
        fi
    done < <(log_files "$1")
    echo '0 none'
}
log_since() { # LOG MARK
    local file size hash newer=()
    read -r size hash <<< "$2"
    while IFS= read -r file; do
        # head stops reading in the middle of the file, which the other program may complain about.
        if ((size)) && [[ $(log_content "$file" 2>/dev/null | head -c "$size" | sha256sum | cut -d' ' -f1) == "$hash" ]]; then
            log_content "$file" | tail -c "+$((size + 1))"
            break
        fi
        newer=("$file" "${newer[@]}")
    done < <(log_files "$1")
    for file in "${newer[@]}"; do log_content "$file"; done
}
