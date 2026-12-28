# runtime

The scripts of the desktop session: what installs it, what a login runs, and what gets a user's Darling prefix ready. Nothing in here names the test harness or a user. The [harness](../harness/README.md) runs the same scripts in places of its own.

## Installed places

[`paths.sh`](paths.sh) says what is in each folder, and the [`SUGARPLUM_RUNTIME_*` variables](../docs/ENVIRONMENT_VARIABLES.md#session-runtime-runtime) replace them.

| Place | What it is |
| --- | --- |
| `/opt/sugarplum/payload` | Our files: these scripts, the compositor, the Mach relay, our libraries. No file of Apple's. |
| `/opt/sugarplum/apple/20G1443` | Apple's files from Big Sur, with the shared cache. |
| `/opt/sugarplum/lock` | An empty file that a running session or install has locked. |
| `/etc/sugarplum/dsmos-key` | The DSMOS key. |
| `/usr/local/bin/sugarplum-session` | The [launcher](session/sugarplum-session.sh) that SDDM starts. |
| `/usr/local/share/wayland-sessions/sugarplum.desktop` | The entry in SDDM's list of sessions. |
| `/etc/sddm.conf.d/sugarplum.conf` | An SDDM setting, so that a login starts a new session. |
| `~/.local/share/sugarplum/prefix` | The user's Darling prefix. Each user has one. |
| `~/.local/state/sugarplum` | The user's logs, and the socket of the running session. |

Only root can change the first seven, and every user can read them. The last two follow `XDG_DATA_HOME` and `XDG_STATE_HOME`.

**For now, only one user should be logged in to a session at a time.** All sessions keep the contents of their windows in the same folder, `/tmp/sugarplum/surfaces`, under names that another session can use too. Other users of the machine can read the window contents in there.

## Install and uninstall

[`install.sh`](install.sh) does both, as root. On the test VM, `just deploy` runs it. Darling itself has to be installed already.

```sh
install.sh install --payload DIR --apple DIR --key FILE
install.sh uninstall
```

- It can run again at any time. What has not changed stays as it is, and the shared cache is not copied again.
- It refuses while any user has a session or another `install.sh` runs. While it runs, a login ends at once and says so.
- Any user can lock `/opt/sugarplum/lock`, and so keep an install waiting for as long as they like.
- It reads the given files with the rights of the user they belong to, and not with root's. If that user cannot read one of them, it fails.
- It makes no prefix and changes none.
- `uninstall` removes what `install` made. The prefixes and logs of the users stay.
- SDDM reads its setting only when it starts. `install` says so if SDDM has to be restarted once.

## What a login does

1. The launcher makes a log folder and takes two locks: the one of `install.sh`, which all sessions share, and `session/lock` in the user's state folder. A user can have one session at a time.
2. [`prepare.sh`](prepare.sh) gets the prefix ready. At the first login it makes the prefix, and the session draws nothing until that is done. At later logins it checks that the prefix is current, and installs the daemons again. If anything in the prefix's `Calculator.app` or `TextEdit.app` is not as Apple's, it replaces that app, and what somebody put in there is lost.
3. The compositor starts, then the Mach relay, Finder and Dock ([`desktop.sh`](desktop.sh)).
4. When the compositor exits, the launcher shuts Darling down and removes the relay from the prefix.

If the prefix cannot be made ready, the session ends before anything is shown, and `session.log` says why.

`prepare.sh` can also be run alone, and fails if the user has a session. If the launcher is killed, `prepare.sh` finishes its work, and until then the user cannot log in again. The same is true for a compositor that is still running.

After an update a prefix can be out of date. The next login then makes a new one beside it and puts that in its place:

- The user's folder in it, `/Users/<name>`, is taken over, without `Library/Caches`.
- **Everything else in the old prefix is lost**, for example files that the user saved in `/Applications` or `/Users/Shared`.
- If anything fails, the old prefix stays as it was. One reason is a file in the user's folder that the user cannot read.

After a prefix was made or made anew, a folder `prefix.new-XXXXXX.workdir` of a few KB can stay beside it. It does no harm. Part of it belongs to root, so only root can remove it. The folder `prefix.workdir` belongs to the prefix and has to stay.

The user's Linux home is not part of the prefix.

## Logs

Each login has a folder of its own, `~/.local/state/sugarplum/logs/session-<stamp>.XXXXXX/`. The link `~/.local/state/sugarplum/session/current` leads to the latest.

| File | From |
| --- | --- |
| `session.log` | The launcher and `prepare.sh`. Look here first if a login ends at once. |
| `wayland.log`, `windowserver.log` | The compositor. |
| `mach-relay.log`, `relay-launchd.log` | The Mach relay. |
| `Finder/`, `Dock/`, `calculator/` | One folder for each app. |

Nothing in `runtime/` deletes old log folders.

## The other scripts

| Script | What it does |
| --- | --- |
| [`prefix.sh`](prefix.sh) | Makes a prefix from scratch and keeps it current ([layers](../harness/README.md#prefix-layers)). |
| [`daemons.sh`](daemons.sh), [`icons.sh`](icons.sh) | Install Big Sur's daemons, with our libraries for them, and the apps in a prefix. |
| [`relay.sh`](relay.sh) | Installs the Mach relay in a prefix and removes it. |
| [`apps.sh`](apps.sh), [`skylight.sh`](skylight.sh) | Start apps on Apple's SkyLight. |
| [`dock-setup.sh`](dock-setup.sh) | Writes the Dock's tile, and the environment of the apps that the Dock starts. |
| [`keyboard-layout.py`](keyboard-layout.py) | Writes the keyboard layout of the apps. |
| [`os-log.sh`](os-log.sh) | Turns on debug-level os_log. |
