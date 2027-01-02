# The Debian package

`sugarplum-desktop` has everything of Sugarplum that isn't Apple's, for Debian 13 on x86_64. It only brings the files and the command `sugarplum`. `sugarplum setup` then installs Sugarplum, with the user's own macOS installer and key. The package isn't published yet.

## Build and test

- `just build-package`, on the Mac, builds what is out of date and writes `dist/packages/sugarplum-desktop_VERSION_amd64.deb` (about 180 MB, nearly all of it Darling). It needs Darling from `just build-darling`, Docker, `media/20G1443` and the DSMOS key in `.env`. The last two are only compared with. It refuses a compositor or a Darling that isn't of this tree.
- `just test-package` installs it in a new `debian:13` container without recommended packages, and tries what apt can do with it: installing it twice, an upgrade, a removal and a purge, and that apt changes nothing during a setup or a session. It also loads every library that our programs and Darling name.
- `just deploy --package` builds it and installs it on the test VM with apt and `sugarplum update`. After that, [`just deploy`](../harness/README.md#deploy) is enough for most changes: it needs no package, because `sugarplum update --from FOLDER` installs the files of a folder instead of those in `/usr/lib/sugarplum/payload`. That option is for development and is not in the command's help: it runs a script of that folder as root. Neither are the commands for [several installed versions](../runtime/README.md#versions).
- [`scripts/test-package.sh`](../scripts/test-package.sh), which `just check` runs, tests the version, the list of files and the check itself without a build.

The version is that of the Rust crates, with the time of the commit and its hash, as in `0.1.0~git20261230.103000.1a2b3c4d`. It ends in `+dirty` if something wasn't committed. The same commit and the same built files give the same bytes.

## What is in it

[`scripts/lib/package.sh`](../scripts/lib/package.sh) has the list. The files of the payload are listed in [`scripts/lib/builds.sh`](../scripts/lib/builds.sh), which `just vm-test` uses too.

| Place | What it is |
| --- | --- |
| `/usr/bin/sugarplum` | The command |
| `/usr/lib/sugarplum/payload/` | What `sugarplum setup` installs in `/opt/sugarplum` ([what each folder is](../runtime/paths.sh)) |
| `/usr/lib/systemd/system/sugarplum-setup.service`, `/usr/lib/sysusers.d/sugarplum-setup.conf` | The service that does the work of the setup, and the user that reads the installer for it |
| `/usr/share/doc/sugarplum-desktop/copyright` | The licences |

There is no entry for the login screen in it: the setup adds that when there is a session to start.

**Nothing of Apple's.** [`scripts/check-package.sh`](../scripts/check-package.sh) runs at the end of each build, and there is no package if it finds something. It first makes sure that `media/20G1443` is complete, since it finds only what it can compare with. It reads every file, also those in the Darling archive, and refuses a file of the installer, a program that is signed with a certificate or has the UUID of one of Apple's, the DSMOS key, and paths of the Mac it was built on. Some files are allowed by their hash, each with its reason, such as the Swift runtime of swift.org. When a new Darling brings another version of them the check fails. Then look at the new files before you put their hashes on the list.

## Dependencies

[`packaging/debian/depends`](../packaging/debian/depends) has them, with who needs what. Most are libraries that Darling opens by name, which is why Debian's tools don't find them. `just test-package` fails if one is missing, and if nothing needs one.

sudo and a login screen are only recommended. Any login screen that is there already is enough (`x-display-manager`), and only without one apt brings SDDM. Its light theme is named first, since SDDM alone brings Debian's Breeze theme and with it all of KDE Plasma: about 1,300 packages instead of 320 on a Debian without a desktop. Sugarplum's entry is a usual Wayland session, but it is only tested with SDDM. The setup says so on a computer with another login screen, and goes on.

## Install, upgrade and remove

[The scripts of the package](../packaging/debian) do little, and all of them can run again:

- **After an installation** the user `sugarplum-setup` is made, and apt says to run `sugarplum setup`. After an upgrade it says `sugarplum update`: until then the installed version stays in use. A version that needs more of macOS's files than the one before makes `sugarplum update` say that some are missing, and name them. `sugarplum setup` then asks for the installer once more.
- **While a setup runs**, apt refuses to upgrade, reinstall or remove the package, because the setup reads its files.
- **Removing the package** first removes Sugarplum with `sugarplum uninstall --yes`: `/opt/sugarplum` with Apple's files and with what a setup that was cut short left there, the key and the entry on the login screen. If somebody has a session, that refuses, and apt leaves the package installed. The files that people made in Sugarplum stay in their homes, and so does the user `sugarplum-setup`.

## Before it can be published

The `copyright` file names the licences of our code, of Darling and of its dyld, and says where the source is. Still missing are the notices of the Rust crates that are linked into our programs, those of the parts of Darling, and an offer of Darling's source that meets the GPL.
