# runtime

The scripts of the desktop session: what installs it, what the system image is made with, what a login runs, and what gets a user's Darling prefix ready. Nothing in here names the test harness or a user. The [harness](../harness/README.md) uses the same installed files, with prefixes and logs of its own. Users get them with the [Debian package](../docs/PACKAGE.md).

## Installed places

[`paths.sh`](paths.sh) says what is in each folder, and the [`SUGARPLUM_RUNTIME_*` variables](../docs/ENVIRONMENT_VARIABLES.md#session-runtime-runtime) replace them.

| Place | What it is |
| --- | --- |
| `/opt/sugarplum/versions/<ID>` | The files of an installed [version](#versions): these scripts, the compositor, the Mach relay, our libraries, and Darling. No file of Apple's. |
| `/opt/sugarplum/payload` | A link to the version that is in use. This link decides. |
| `/opt/sugarplum/payload.previous` | A link to the version before, if there is one. |
| `/opt/sugarplum/chosen` | A link to the version to go back to. It is there only while a temporary version is in use. |
| `/opt/sugarplum/apple/20G1443` | Apple's files from Big Sur, with the shared cache. |
| `/opt/sugarplum/images/<ID>` | A [system image](#the-system-image). Others than root can enter only the one in use. |
| `/opt/sugarplum/current` | A link to the image that is in use, which is the one of `payload`. |
| `/opt/sugarplum/previous` | A link to the image of `payload.previous`, which can be the one in use. Neither is there without the other. |
| `/opt/sugarplum/lock` | An empty file that a running session or install has locked. |
| `/etc/sugarplum/dsmos-key` | The DSMOS key. |
| `/usr/local/bin/sugarplum-session` | The [launcher](session/sugarplum-session.sh) that SDDM starts. |
| `/usr/local/share/wayland-sessions/sugarplum.desktop` | The entry in SDDM's list of sessions. |
| `/etc/sddm.conf.d/sugarplum.conf` | An SDDM setting, so that a login starts a new session. |
| `~/.local/share/sugarplum/prefix` | The user's Darling prefix. Each user has one. |
| `~/.local/state/sugarplum` | The user's logs, and the socket of the running session. |

Only root can change the first thirteen, and every user can read them, but for the images that are not in use. The last two follow `XDG_DATA_HOME` and `XDG_STATE_HOME`.

Several users can be logged in to a session at once. The contents of a window are in memory that only the app and the compositor of its session have, so other users can neither read nor change them.

## Install, roll back and uninstall

[`install.sh`](install.sh) does it, as root. `sugarplum setup` and `sugarplum update` run it, and so does `just vm-test` on the test VM. Darling is in the payload.

```sh
install.sh install --payload DIR [--apple DIR] [--key FILE] [--repair] [--development] [--name NAME] [--temporary]
install.sh rollback
install.sh switch NAME|ID
install.sh back
install.sh remove NAME|ID
install.sh uninstall
install.sh tidy
install.sh in-use
```

- It can run again at any time. What has not changed stays as it is, and the shared cache is not copied again. Without `--apple` or `--key`, the installed ones stay.
- It makes a new system image if anything that goes into one has changed, and then switches to it. The version before stays with its image, and so do [versions with a name](#versions).
- `rollback` switches to that version, and keeps the one of now. So a second `rollback` comes back. It also works after a change that is in no image, such as one of the compositor. If the image is another one, its files are checked first.
- With `--development`, the installed version has a file `development` with the folder that it came from, and `sugarplum doctor` says so. `sugarplum update --from FOLDER` and the harness install this way. The file goes with its version in a switch, and the next `install` of the same files without the option removes it. A payload that differs in nothing else is no new version, so the one before stays.
- It refuses while any user has a session or another `install.sh` runs, and it does not switch to another image while a Darling runs from one. All that a Darling uses without a session is in its image, so an update or a `rollback` of our other files does not mind it. While it runs, a login ends at once and says so.
- `in-use` says whose session or Darling that is, and changes nothing.
- If it is cut short, the old version is in use, or the new one, or no session starts. The next run that changes something puts that in order first, and `rollback` still has the right version to go to.
- The exit codes and what `--progress` prints are at the top of the script, for programs that call it.
- Any user can lock `/opt/sugarplum/lock`, and so keep an install waiting for as long as they like. The error then names the program and the user, so that root can end it.
- What a run that was cut short left takes no space from the next one, which removes it first. `tidy` does only that, and removes the versions that do not have to stay. `sugarplum setup` runs it before it unpacks an installer.
- It reads the given files with the rights of the user they belong to, and not with root's. If that user cannot read one of them, it fails.
- It makes no prefix and changes none.
- `uninstall` removes what `install` and `sugarplum setup` made, also images that are damaged and what was cut short. If something of that can't be removed, it fails. The prefixes and logs of the users stay. So does a file in `/opt/sugarplum` that isn't Sugarplum's, and it says so.
- SDDM reads its setting only when it starts. `install` says so if SDDM has to be restarted once.

### Versions

Several versions can be installed side by side, so that somebody who works on Sugarplum can go from one branch to another without a new build or copy. `sugarplum versions` lists them, `sugarplum switch NAME` goes to one, and `sugarplum versions remove NAME` removes one. The names come from `sugarplum update --from FOLDER --name NAME`. [`just deploy`](../harness/README.md#deploy) and `just vm-test` use the name of the branch. All of this is for development, so the command's help does not show it, and a user who installs the package has only the version in use and the one before.

- A version has an ID of 12 hex digits, and can have a name. The same files with another name are another version. Files that are the same in two versions, such as Darling's archive, are one file on the disk, and two versions can have the same image. So another version takes little space.
- `switch` copies and builds nothing. It takes the newest version of that name, and checks the files of its image first if that is another one. The next `rollback` comes back.
- The version in use, the one before and the chosen one always stay. Of the others, an install removes those without a name, those that have a newer one of the same name, and those whose image is gone. Of the rest the last 8 that were used stay. If the disk is full, the one that was used longest ago goes first.
- With `--temporary` a version is in use only until `back`, which goes to the one before it: the chosen one. A temporary version never is the one that `rollback` goes to. Any other `install`, `switch` or `rollback` goes back first. `just vm-test` installs this way.
- `remove` refuses to remove the version in use and the chosen one.
- An installation from before there were versions becomes one with them at the next run. Nothing is copied for that.

All versions use the same prefix of a user:

- Each login moves away what hides a file of the image in use ([more](#what-a-login-does)), also after a switch.
- What an app wrote with one version is there in another one, also if the older one does not know it.
- A prefix that another version has made with another layout (`layout` in `.sugarplum-image-prefix`) is refused. `session.log` says so.

## The shared cache

All of Apple's libraries are in one file, the shared cache. dyld unpacks the pointers in it when a program starts, in memory of the program's own: about 200 MB each. We map the cache at the address that it was made for, so the result is the same every time. So the installer does that once, with [`cache.py`](cache.py), and then all programs share the file's pages.

- It works on a copy, which takes the place of the installed file in one step. For that it needs 2.4 GB of free space for a moment. Without them it says so and leaves the file as it is: all works as before, only with more memory, until the next version is installed.
- An installation from before this gets it with the next version, without the Big Sur installer.
- At another address all pointers in the adjusted file would be wrong. So its header says that it cannot be moved.
- All versions share the file, and it stays adjusted after a `rollback` or `back`. Our programs of any version run with it. But a `sugarplum` command from before this says that it is not as Apple made it, and then refuses to update. A newer package helps.
- It no longer is the file that Apple made. `sugarplum doctor` knows the hash of both. Tools that look into the cache should read the one in `media/`.

## The system image

An image has everything that is the same for all users: Darling, Big Sur's files, our libraries and daemons. Darling shows it to the apps with the user's prefix on top, so the prefix has only what the user and the running system write.

- [`image.py`](image.py) makes an image from the payload and Apple's files. [`image.manifest`](image.manifest) says what goes in, line by line.
- Nothing ever writes to a finished image. An update makes a new one beside it and only then moves the link `current`. A file that has not changed is the same file in both, so a new image takes little space.
- The ID comes from all the files that the image is made from. `image.json` in the image has their hashes, and those of every file in it. `image.py verify IMAGE` compares the files with it.
- An install reads the image in use only with `--repair`. If a file in it was damaged, it makes the image again from the payload and Apple's installed files, and exchanges the two in one step. It needs neither the installer nor the key for that. It refuses while a Darling runs. `sugarplum setup` does all of this, and `sugarplum doctor` only looks. The other versions stay as they are: if one has the same damaged file, `rollback` and `switch` refuse to go to it.
- An image that is not in use has the mode 0700, so that nobody can start the old Darling in it, which is setuid. Its files are never touched, since they can be those of the image in use too.
- An older image is checked before it is used again, and so is every file that a new image shares with the one before. What is damaged is made again.

## What a login does

1. The launcher makes a log folder and takes two locks: the one of `install.sh`, which all sessions share, and `session/lock` in the user's state folder. A user can have one session at a time.
2. [`prepare.sh`](prepare.sh) gets the prefix ready. At the first login it makes the prefix, and the session draws nothing until that is done. At later logins it only moves away what hides a file of the image, and writes some small files for the daemons.
3. The compositor starts, then the Mach relay, the render server, Finder and Dock ([`desktop.sh`](desktop.sh)). The compositor takes only the render server of this prefix. If the relay or the render server does not start, the session ends.
4. The render server draws the windows of all apps. If it stops, the compositor ends the session with the status 4, because the apps cannot connect to another one.
5. When the compositor exits, the launcher shuts Darling down and removes the relay and the render server from the prefix.

If the prefix cannot be made ready, the session ends before anything is shown, and `session.log` says why.

`prepare.sh` can also be run alone, and fails if the user has a session. If the launcher is killed, `prepare.sh` finishes its work, and until then the user cannot log in again. The same is true for a compositor that is still running.

An update of the image keeps the whole prefix. But a file in it can hide one of the image: an old copy of a library, or a file of the system that was overwritten or deleted in Darling. Each login looks for those and moves them to the same path in `~/.local/share/sugarplum/prefix.set-aside/<ID>/`, so that the image's file is back. Nothing is deleted. What cannot be looked at or moved stays, and `session.log` says so.

One case is not seen: a folder of the system that was deleted in Darling and then made again. The overlay file system marks it as opaque, and it hides all that the image has in it.

A prefix from before there were images has the whole system in it. The next login makes a new one, and carries over what the user has in the old one:

- all of `Users` and `Library/Preferences`;
- from `Library`, `Applications`, `opt` and `usr/local` what the image does not have;
- but no `Library/Caches`, neither the system's nor a user's.

All else stays only in the old prefix, such as `private/var` and `private/etc`. That one stays beside the new one, unchanged, as `prefix.before-images`. The user can delete it once they miss nothing.

If a file cannot be read or something else fails, the old prefix stays untouched, but the login fails until that is solved. `session.log` names the file. Make it readable, or move it out of the old prefix, and log in again.

After a prefix was made, a folder `prefix.new-XXXXXX.workdir` of a few KB can stay beside it. It does no harm. Part of it belongs to root, so only root can remove it. The folder `prefix.workdir` belongs to the prefix and has to stay.

The user's Linux home is not part of the prefix.

## Logs

Each login has a folder of its own, `~/.local/state/sugarplum/logs/session-<stamp>.XXXXXX/`. The link `~/.local/state/sugarplum/session/current` leads to the latest.

| File | From |
| --- | --- |
| `session.log` | The launcher and `prepare.sh`. Look here first if a login ends at once. |
| `wayland.log`, `windowserver.log` | The compositor. To have it log each message and event, create `~/.local/state/sugarplum/session/server-debug` before you log in. This makes the apps slower. |
| `mach-relay.log`, `relay-launchd.log` | The Mach relay. To have it log each message, create `~/.local/state/sugarplum/session/relay-debug` before you log in. This makes the apps slower. |
| `render-server.log`, `render-server-launchd.log` | The render server. The second has QuartzCore's own messages. |
| `Finder/`, `Dock/`, `calculator/` | One folder for each app. |

Nothing in `runtime/` deletes old log folders.

## The other scripts

| Script | What it does |
| --- | --- |
| [`prefix.sh`](prefix.sh), [`prefix-files.py`](prefix-files.py) | Make a prefix, and move away what hides a file of the system image. |
| [`daemons.sh`](daemons.sh) | Writes what Big Sur's daemons need in a prefix: the jobs that run as the user, the folders that they write in and their settings. The daemons are in the image. |
| [`relay.sh`](relay.sh) | Installs the job of the Mach relay in a prefix and removes it. |
| [`render-server.sh`](render-server.sh) | Installs the job of the render server in a prefix and removes it, and says which program the compositor has to trust. |
| [`apps.sh`](apps.sh), [`skylight.sh`](skylight.sh) | Start apps on Apple's SkyLight. |
| [`dock-setup.sh`](dock-setup.sh) | Writes the Dock's tile, and the environment of the apps that the Dock starts. |
| [`keyboard-layout.py`](keyboard-layout.py) | Writes the keyboard layout of the apps. |
| [`cache.py`](cache.py) | Adjusts the installed [shared cache](#the-shared-cache) for all programs. The installer runs it. |
| [`os-log.sh`](os-log.sh) | Turns on debug-level os_log. |
