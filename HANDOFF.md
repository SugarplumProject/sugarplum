# Sugarplum handoff

> What you need to resume work: what runs, the VM, the build pins and the commands. Status, bugs and next steps are not here but on GitHub ([where everything is](ROADMAP.md)). Results and history go to [checkpoints.md](docs/archive/checkpoints.md), and the December 10 laptop bring-up is in [debian13-laptop.md](docs/archive/debian13-laptop.md).

## Where to resume

Pick work from the [project board](https://github.com/orgs/SugarplumProject/projects/1), or let [`/work-session`](.claude/skills/work-session/SKILL.md) suggest some.

## What runs

- **Apps:** Calculator, TextEdit, Finder, Dock, SystemUIServer and ControlCenter from Big Sur run on Apple's SkyLight, in every test mode and in the SDDM desktop session. SkyLight's Mach messages reach our compositor through [`sugarplum-mach-relay`](https://github.com/SugarplumProject/rust/blob/main/crates/mach-relay/src/relay.rs) and are answered in [`sugarplum-windowserver-base`](https://github.com/SugarplumProject/rust/blob/main/crates/windowserver-base/src/skylight.rs). Apple's CoreAnimation render server, in a [process of its own](https://github.com/SugarplumProject/rust/blob/main/crates/render-server/src/main.rs), draws the windows of all apps. When it stops, the session ends. A login starts Dock, Finder, ControlCenter and SystemUIServer.
- **Apple's daemons:** `launchservicesd`, `lsd`, the icon services, `filecoordinationd`, `appleeventsd` and the font daemons, with [shims](https://github.com/SugarplumProject/compat/blob/main/README.md). `runningboardd` is our replacement ([#145](https://github.com/SugarplumProject/sugarplum/issues/145)), and `revisiond` does not run ([#168](https://github.com/SugarplumProject/sugarplum/issues/168)).
- **Display:** 1280×800 points at 1× or 2×, on DRM/KMS or nested in KDE (winit).
- **Repositories:** the code is in [submodules](AGENTS.md#repository-layout), and our Darling changes are commits in [forks](docs/DARLING_FORKS.md).
- **What to expect from a run:** `paired` looks for Calculator's View menu once after a fixed wait, so it can fail on a slow VM ([#165](https://github.com/SugarplumProject/sugarplum/issues/165)). The only call the runs leave unhandled is `HWCaptureWindowListToIOSurface` ([#153](https://github.com/SugarplumProject/sugarplum/issues/153)).

## Environment

Runtime keys use `SUGARPLUM_*` / `DARLING_*` per [ENVIRONMENT_VARIABLES.md](docs/ENVIRONMENT_VARIABLES.md). A repo-root `.env` must define `DARLING_DSMOS_KEY`.

| Item | Pinned value or status |
| --- | --- |
| Runtime host | Apple Silicon-hosted Debian 13 x86_64 VM with KDE Wayland and `virgl (Apple M3)`. |
| Build host | Apple Silicon Mac, native arm64 Debian 13 container in OrbStack, cross-compiling to x86_64. |
| Darling | [Our fork](https://github.com/SugarplumProject/darling/tree/sugarplum) at the commit pinned in `darling`: upstream `a4b12bd62203` plus [our fixes](docs/DARLING_FORKS.md). |
| Apple media | Big Sur 11.7.11 (`20G1443`), Intel x86_64 slice. |

## Active runtime workflow

- The development workspace is `~/sugarplum-work`. Staging migrates the previous workspace and leaves a symlink for absolute paths stored in existing prefixes.
- On a new VM run `just vm-bootstrap` first (`--check` to see what is pending). Every `just vm-test` mode and `just deploy` install the current tree in `/opt/sugarplum`, as a [version](runtime/README.md#versions) with the name of the branch: our files, and a read-only [system image](runtime/README.md#the-system-image) with Darling and Big Sur's files. A prefix has only what a user and the running system write. Each runner has its own in `~/sugarplum-work`, and each user's is `~/.local/share/sugarplum/prefix`. The bootstrap also makes SDDM log the user in to KDE at boot; KDE is then on tty2, and the DRM runners find its VT themselves.
- `just vm-test` first builds and copies to the VM whatever differs from the working tree, compositor included, and the run fails if it did not use exactly those files ([how](harness/README.md#current-binaries)). Do not copy binaries by hand. Each run ends its check with a `BINARIES` line and saves `binaries.txt` in its logs; quote that line with a result.
- Runtime logs and screenshots are kept locally in gitignored `logs/vm/` (and build logs in `logs/build/`).
- Keep the [verified cache selection](config/cache-allowlists/calculator-boundary-selection.txt), [patched dyld](https://github.com/SugarplumProject/darling-dyld/tree/cache-probe), [overlays](https://github.com/SugarplumProject/compat/blob/main/README.md), and Apple UI and ICU/ATS resources together in the isolated runtime setup.
- Our dyld with its `libdyld` takes the place of Darling's in the image. Never change a finished image, or the Darling of older working trees in `/usr/local/libexec/darling`.

## Common commands

Run `just` from the repository root for the [recipe list](Justfile):
- `just check` — runs `cargo fmt --check`, `cargo clippy`, `cargo test` and `cargo doc` for macOS crates, and the Cargo manifest and Markdown link checks.
- `just build-windowserver` — cross-compiles `sugarplum-windowserver` to `dist/windowserver/sugarplum-windowserver`.
- `just build-windowserver --check` — Linux Clippy and rustdoc, plus test binaries in `dist/windowserver/tests/` to run on the VM. `just check` cannot build the compositor, so run this after changing it.
- `just build-darling` — cross-builds Darling for the system image via `scripts/cross-build-darling.sh`.
- `just build-overlays` — builds the overlay libraries into `dist/overlays/`, the Mach relay and the render server into `dist/mach-o/`, and the test programs into `dist/probes/`.
- `just build-package` — builds the [Debian package](docs/PACKAGE.md) into `dist/packages/` and checks that it has nothing of Apple's. `just test-package` tries it in a container.
- `just extract-media [INSTALLER]` — extracts Big Sur `20G1443` media into `media/20G1443/`.
- `just deploy` — makes the VM's files current, then installs them for every user of the VM with `sugarplum update --from`. The next login updates the user's prefix. The versions of other branches stay: on the VM, `sugarplum versions` lists them and `sugarplum switch NAME` goes to one. A `just vm-test` leaves the deployed version in use when it is over. `just deploy --package` builds and installs the [Debian package](docs/PACKAGE.md) instead: once on a new VM, and when `just deploy` asks for it.
- `just vm-bootstrap [--check] [--prefixes]` — idempotent clean-VM setup from the Big Sur installer (`SUGARPLUM_HARNESS_INSTALLER`).
- `just vm-stage` — builds and copies whatever is out of date without running a test. `just vm-test` does this itself.
- `just vm-test [mode]` — makes the VM's files current, then runs VM verification (`paired`, `calculator`, `layout-de`, `textedit-windows`, `scroll`, `finder-browse`, `menus`, `icons`, `dock-launch`, `desktop-session`, `sddm-session`, `controlcenter`, `suite`, etc.).
- `just vm-run 'COMMAND'` — runs a command on the VM under its [lock](docs/VM_TESTING.md), for runners started by hand.

## Build and packaging

- Darling cross-build archive: `dist/darling-efee8fd4c4e7-x86_64-debian13-opt-sugarplum-current.tar.zst` (~173 MB, rooted at `opt/sugarplum/current`, built December 31 from [our forks](docs/DARLING_FORKS.md), sha256 `be89ace6da3cf50d66c3f248920f21d8b284e950f4fe4e17037631aa4948274e`). Builds are not byte-reproducible, and the first configure of a build folder leaves unused `/work/build` search paths in the libraries that a later one does not.
- OrbStack reuses the source, build and ccache volumes `aqua4darling-src`, `aqua4darling-build-opt-sugarplum-current` and `aqua4darling-ccache`. `just build-dyld-probe` uses the same.

## Extracted Big Sur media

- Any Big Sur 11.7.11 (`20G1443`) installer works: `InstallAssistant.pkg`, `SharedSupport.dmg`, or a USB stick or image made by createinstallmedia. `just extract-media` ([media.sh](harness/tools/media.sh)) extracts everything with `sugarplum extract`, which compares it with what Apple shipped.
- `media/20G1443/` holds the 2.45 GB Intel dyld shared cache (`dyld`), `daemons`, the resources of the system image (`ui`, `opencl`, `core`, `finder-icons`, `wallpaper`, `menu-bar`), Calculator and TextEdit (`apps`), and what only the harness uses (`extras`: WindowServer and the VPN menu extra). A `media/` with `root/` or `ui-resources/` is from before and has to be extracted again; the scripts say what to remove. Keep all Apple files local and gitignored. After a change that adds a tree, such as `wallpaper` and `menu-bar` on January 2, extract again and run `just vm-bootstrap`, which copies it to the VM.
