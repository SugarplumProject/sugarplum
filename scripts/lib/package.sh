# shellcheck shell=bash disable=SC2154
# Sourced after builds.sh by build-package.sh, check-package.sh, their tests and harness/vm/vm-deploy.sh: the version of the Debian
# package, and the only list of its files.

# "source|path in the package|mode" for every file of it. The builds have to be current. The control file and the copyright have places
# to fill in, which build-package.sh does.
package_table() {
    local rows file place mode
    rows=$(payload_table) || exit 1
    while IFS='|' read -r file place mode; do echo "$file|usr/lib/sugarplum/payload/$place|$mode"; done <<< "$rows"
    package_command_table
    echo 'packaging/debian/copyright|usr/share/doc/sugarplum-desktop/copyright|644'
}
# Those that work where the package puts them, and are not installed from there. `just deploy` compares them with the ones on the VM.
package_command_table() {
    echo 'dist/sugarplum/sugarplum|usr/bin/sugarplum|755'
    echo 'rust/crates/installer/setup/systemd/sugarplum-setup.service|usr/lib/systemd/system/sugarplum-setup.service|644'
    echo 'rust/crates/installer/setup/systemd/sugarplum-setup.sysusers.conf|usr/lib/sysusers.d/sugarplum-setup.conf|644'
}

# When the commit was made. Everything in the package has this time.
package_time() { git show -s --format=%ct HEAD; }

# VERSION~gitDATE.TIME.COMMIT, with +dirty if anything here or in a submodule isn't committed. dpkg puts these in the order of the
# commits, and all of them before VERSION itself. The time is in it because two commits of a day would otherwise go by their hash.
package_version() {
    local version when commit changes
    version=$(sed -n '/^\[workspace\.package\]/,/^\[/s/^version = "\(.*\)"$/\1/p' rust/Cargo.toml)
    [[ $version =~ ^[0-9]+(\.[0-9]+)*$ ]] || die 'rust/Cargo.toml does not say the version'
    when=$(TZ=UTC git show -s --format=%cd --date=format-local:%Y%m%d.%H%M%S HEAD) || exit 1
    commit=$(git rev-parse --short=8 HEAD) || exit 1
    changes=$(git status --porcelain) || exit 1
    echo "$version~git$when.$commit${changes:+ +dirty}" | tr -d ' '
}

# Where build-package.sh puts the package.
package_file() { echo "dist/packages/sugarplum-desktop_${1}_amd64.deb"; } # VERSION

package_depends() { sed 's/#.*//; /^ *$/d' packaging/debian/depends | paste -sd, - | sed 's/,/, /g'; }
