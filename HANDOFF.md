# Sugarplum handoff

> What you need to resume work: what runs, the VM, the build pins and the commands. Status, bugs and next steps are not here but on GitHub ([where everything is](ROADMAP.md)). Results and history go to [checkpoints.md](docs/archive/checkpoints.md), and the December 10 laptop bring-up is in [debian13-laptop.md](docs/archive/debian13-laptop.md).

## Where to resume

Pick work from the [project board](https://github.com/orgs/SugarplumProject/projects/1), or let [`/work-session`](.claude/skills/work-session/SKILL.md) suggest some.

## What runs

- **Apps:** Calculator, TextEdit, Finder, Dock, SystemUIServer and ControlCenter from Big Sur run on Apple's SkyLight, in every test mode and in the SDDM desktop session. SkyLight's Mach messages reach our compositor through [`sugarplum-mach-relay`](https://github.com/SugarplumProject/rust/blob/main/crates/mach-relay/src/relay.rs) and are answered in [`sugarplum-windowserver-base`](https://github.com/SugarplumProject/rust/blob/main/crates/windowserver-base/src/skylight.rs). An inserted [library](https://github.com/SugarplumProject/rust/blob/main/crates/layer-readback/src/lib.rs) reads the pixels back in each app.
- **Apple's daemons:** `launchservicesd`, `lsd`, the icon services and `filecoordinationd`, with [shims](https://github.com/SugarplumProject/compat/blob/main/README.md). `runningboardd` is our replacement ([#145](https://github.com/SugarplumProject/sugarplum/issues/145)), and `revisiond` does not run ([#168](https://github.com/SugarplumProject/sugarplum/issues/168)).
- **Display:** 1280×800 points at 1× or 2×, on DRM/KMS or nested in KDE (winit).
- **Repositories:** the code is in [submodules](AGENTS.md#repository-layout), and our Darling changes are commits in [forks](docs/DARLING_FORKS.md).
- **What to expect from a run:** `finder` and `dock` end at their time limit. `paired` looks for Calculator's View menu once after a fixed wait, so it can fail on a slow VM ([#165](https://github.com/SugarplumProject/sugarplum/issues/165)). The only call the runs leave unhandled is `HWCaptureWindowListToIOSurface` ([#153](https://github.com/SugarplumProject/sugarplum/issues/153)).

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
- On a new VM run `just vm-bootstrap` first (`--check` to see what is pending). Every runner assembles its own prefix on first use (see [Prefix layers](harness/README.md)); the SDDM session is installed in `/opt/sugarplum`, and each user's prefix is `~/.local/share/sugarplum/prefix` with the `finder` layer, made at the login ([`runtime/`](runtime/README.md)). Native controls use `~/sugarplum-work/bin/sugarplum-windowserver`. The bootstrap also makes SDDM log the user in to KDE at boot; KDE is then on tty2, and the DRM runners find its VT themselves.
- `just vm-test` first builds and copies to the VM whatever differs from the working tree, compositor included, and the run fails if it did not use exactly those files ([how](harness/README.md#current-binaries)). Do not copy binaries by hand. Each run ends its check with a `BINARIES` line and saves `binaries.txt` in its logs; quote that line with a result.
- Runtime logs and screenshots are kept locally in gitignored `logs/vm/` (and build logs in `logs/build/`).
- Keep the [verified cache selection](config/cache-allowlists/calculator-boundary-selection.txt), [patched dyld](https://github.com/SugarplumProject/darling-dyld/tree/cache-probe), [overlays](https://github.com/SugarplumProject/compat/blob/main/README.md), and Apple UI and ICU/ATS resources together in the isolated runtime setup.
- The `base` layer installs our dyld with its `libdyld`, and `iokitd` from the Darling archive as `usr/sbin/iokitd` in each prefix; keep stock `/usr/local/libexec/darling` unchanged.

## Common commands

Run `just` from the repository root for the [recipe list](Justfile):
- `just check` — runs `cargo fmt --check`, `cargo clippy`, `cargo test` and `cargo doc` for macOS crates, and the Cargo manifest and Markdown link checks.
- `just build-windowserver` — cross-compiles `sugarplum-windowserver` to `dist/windowserver/sugarplum-windowserver`.
- `just build-windowserver --check` — Linux Clippy and rustdoc, plus test binaries in `dist/windowserver/tests/` to run on the VM. `just check` cannot build the compositor, so run this after changing it.
- `just build-darling` — cross-builds Darling via `scripts/cross-build-darling.sh`.
- `just build-overlays` — builds the overlay libraries into `dist/overlays/`, the readback library and the Mach relay into `dist/mach-o/`, and the test programs into `dist/probes/`.
- `just extract-media --media InstallAssistant.pkg` — extracts Big Sur `20G1443` media into `media/20G1443/`.
- `just deploy` — makes the VM's files current, then installs the SDDM session from them for every user of the VM. The next login updates the user's prefix.
- `just vm-bootstrap [--check] [--prefixes]` — idempotent clean-VM setup from the Big Sur installer (`SUGARPLUM_HARNESS_INSTALLER`).
- `just vm-stage` — builds and copies whatever is out of date without running a test. `just vm-test` does this itself.
- `just vm-test [mode]` — makes the VM's files current, then runs VM verification (`paired`, `calculator`, `layout-de`, `textedit-windows`, `scroll`, `finder-browse`, `menus`, `dock`, `icons`, `dock-launch`, `desktop-session`, `sddm-session`, `systemuiserver`, `controlcenter`, `suite`, etc.).
- `just vm-run 'COMMAND'` — runs a command on the VM under its [lock](docs/VM_TESTING.md), for runners started by hand.

## Build and packaging

- Darling cross-build archive: `dist/darling-9898db4b29af-x86_64-debian13.tar.zst` (~173 MB, 66,785 entries rooted at `usr/local`, built December 27 from [our forks](docs/DARLING_FORKS.md), sha256 `eb637b7f4a5aab024c12730109d0b864a4a279f283b4bf46ca25631ff475cbc8`). Builds are not byte-reproducible, and the first configure of a build folder leaves unused `/work/build` search paths in the libraries that a later one does not.
- OrbStack reuses the existing source, build, and ccache volumes `aqua4darling-src`, `aqua4darling-build`, and `aqua4darling-ccache`.

## Extracted Big Sur media

- Any Big Sur 11.7.11 (`20G1443`) installer works: `InstallAssistant.pkg`, a createinstallmedia ISO, `SharedSupport.dmg` or the OTA zip ([ota-source.sh](harness/tools/ota-source.sh)). [extract-bootstrap-media.sh](harness/tools/extract-bootstrap-media.sh) extracts everything the prefixes need with one mount.
- `media/20G1443/` holds the 2.45 GB Intel dyld shared cache, complete bundles for Calculator, TextEdit, Finder, Dock, SystemUIServer, ControlCenter, and WindowServer, and the UI, ICU and icon resources; `media/lsd-probe` and `media/icons` hold `lsd` and IconServices. Keep all Apple files local and gitignored.
