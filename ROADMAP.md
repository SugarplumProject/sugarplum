# Sugarplum roadmap

**Goal** — Run unmodified Intel Big Sur 11.7.11 (`20G1443`) apps and desktop shell on Debian 13 x86_64 through Darling and Apple's frameworks. A user should be able to browse a folder in Finder, launch Calculator from the Dock, switch to TextEdit and back, and use the focused app's menus in one native Wayland session.

**Stage** — Prototype, unversioned. The [release stages](#release-stages) define alpha, beta and 1.0.

This file holds what does not change from week to week: the vision, the first milestones, the release stages and how startup is accepted. Everything else has one other home:

| What | Where |
| --- | --- |
| Goals, their plans and **Done** tests, bugs and gaps | [Issues](https://github.com/SugarplumProject/sugarplum/issues); goals have the label [`goal`](https://github.com/SugarplumProject/sugarplum/issues?q=is%3Aissue+label%3Agoal) |
| Status, priority, order and what blocks what | The [project board](https://github.com/orgs/SugarplumProject/projects/1) |
| How to resume work: VM, pins, commands | [HANDOFF.md](HANDOFF.md) |
| Dated evidence and history | [checkpoints.md](docs/archive/checkpoints.md) |
| App tiers, supported releases, names | [RELEASES.md](docs/RELEASES.md) |

The [feasibility analysis](docs/analysis/ANALYSIS.md) explains the original design choices.

## Milestones

| Order | Status | What counts as done |
| --- | --- | --- |
| 1. Apple apps on Wayland | Verified on the configured VM | [Calculator](docs/archive/checkpoints.md#big-sur-calculator-on-the-debian-13-vm) displays `5` after `2 + 3 =`. [TextEdit and Calculator](docs/archive/checkpoints.md#native-event-port-and-launchservices-notifications-on-the-debian-13-vm) share a compositor, accept input and switch menu bars with focus. |
| 2. Reliable startup | Verified on the configured VM | Both controls pass repeatedly on the first launch. Every failed attempt leaves enough evidence to classify it. See the [acceptance test](#reliable-startup). |
| 3. Finder | [Verified on the configured VM](docs/archive/checkpoints.md#finder-registration-and-first-desktop-frame) | Open a local folder, show its actual contents, select with the pointer, navigate with the keyboard, quit and repeat after relaunch. |
| 4. Owned display stack | [Verified on the configured VM](docs/archive/checkpoints.md#owned-display-stack-on-the-debian-13-vm). With KDE logged in, logout returns to KDE; return to the greeter with no other session is untested | `sugarplum-windowserver` drives the VM's virtio-gpu through DRM/KMS and reads input through libinput on its own VT under seatd, while KDE stays logged in on its own VT. It draws its own cursor and saves screenshots from its own frame. All startup controls and `finder-browse` pass on this backend without KDE shortcut blocking, window maximizing or Spectacle. SDDM lists a Sugarplum session that starts the windowserver and returns to the greeter on logout. See the [plan](docs/archive/checkpoints.md#owned-display-stack-plan). |
| 5. Menus across apps | [Verified on the configured VM](docs/archive/checkpoints.md#menu-commands-and-close-on-drm) | Switch among Finder, TextEdit and Calculator. Open a menu and invoke an observable action in each. Closing the focused window restores the correct owner and input target. |
| 6. Dock | [Verified on the configured VM](docs/archive/checkpoints.md#dock-tiles-persistent-launch-and-reactivation-on-drm) | Apple's Dock renders, launches Calculator, then reactivates the same running instance after focus moves to Finder. Verify window stacking, keyboard focus and menu ownership together. |
| 7. Desktop session | Verified on the configured VM. [Login and relaunch](docs/archive/checkpoints.md#calculator-exit-notifications-same-login-relaunch-and-skylight-shared-backing-fix-on-drm) and [shared status items](docs/archive/checkpoints.md#shared-status-items-on-drm) passed. | Start Finder and Dock together from a fresh session, complete the goal above, quit and restart cleanly. Then add SystemUIServer menu extras one at a time, implement multi-item placement, and evaluate ControlCenter last. |

The server is [Smithay](https://github.com/SugarplumProject/rust/tree/main/crates/windowserver), with a DRM/KMS backend and a nested winit backend on KDE Wayland. All apps run on Apple's SkyLight, which talks to it in Big Sur's own Mach messages; Apple's render server, in a process of its own, draws their windows into shared memory. Our own SkyLight is removed ([goal 27](https://github.com/SugarplumProject/sugarplum/issues/101)). Apple's `launchservicesd` tracks application state. Use DRM/KMS for desktop milestones to avoid interference from KDE shortcuts, window management and the host cursor. Keep nested winit for development. Apple's WindowServer (apart from the [spike](https://github.com/SugarplumProject/sugarplum/issues/41)), X11/Xephyr, Spaces and Mission Control are outside the first session target. Linux apps, loginwindow, the boot screen and Tahoe are [later goals](#goals).

## Goals

Most goals extend the desktop session after milestone 7. They differ in cost and risk, which each [goal's issue](https://github.com/SugarplumProject/sugarplum/issues?q=is%3Aissue+label%3Agoal) names, and the [board](https://github.com/orgs/SugarplumProject/projects/1) has their order in "Roadmap order". The newer macOS releases come last, once the rest of the code has matured, with macOS 27 on ARM64 at the very end.

Running Apple's own WindowServer on fake IOKit services was [tried and stopped](https://github.com/SugarplumProject/sugarplum/issues/41).

## Release stages

The project follows [Semantic Versioning](https://semver.org/). 1.0 is a usable desktop on one macOS release, not the end of the roadmap. The macOS upgrades and the ARM64 port come after it.

| Stage | Versions | What may change |
| --- | --- | --- |
| Prototype (now) | Unversioned, or `0.0.x` | Anything. Only the developers use it. |
| Alpha | `0.1.0`, `0.2.0`, … | Anything, between minor versions. Each alpha adds goals. |
| Beta | `1.0.0-beta.1`, `1.0.0-beta.2`, … | Only fixes. Features and the public interface are frozen for 1.0. |
| Release candidate | `1.0.0-rc.1`, … | Only fixes for release blockers. |
| Release | `1.0.0` | The public interface is stable from here on. |

### Public interface

SemVer versions the public interface, so it is defined here:

- **Public:** the setup and uninstall commands and their options, the configuration file format, the documented environment variables that users set, the user data layout that upgrades must keep, the session names registered with the display manager, and the supported platforms (Debian release, macOS release and architecture).
- **Internal:** the SkyLight-to-windowserver IPC, the crate APIs and the harness. All components ship together, so these can change in any release.

### Alpha (`0.1.0`)

The first version someone else can install and try:

- Milestones 1–7: the complete Big Sur desktop session.
- [Retina scaling](https://github.com/SugarplumProject/sugarplum/issues/6) stage 1, so the UI is the right size on HiDPI screens.
- A first version of the [installer](https://github.com/SugarplumProject/sugarplum/issues/17). Nobody else can try the project without it, and it is how the project avoids distributing Apple files.
- A way to collect logs for bug reports, and a list of known issues.
- Tested on the development VM and at least one real machine.

Later alpha versions each add goals until the 1.0 scope is reached.

### Beta (`1.0.0-beta.1`)

**1.0 scope:** everything that makes it a daily desktop, including the login screen. The goals are those in the milestone [`1.0.0-beta.1`](https://github.com/SugarplumProject/sugarplum/milestones). The boot screen, GPU acceleration (unless speed demands it), Apple's render server, custom icons and appearance, and the macOS upgrades come after 1.0.

To enter beta:

- Every 1.0 goal passes its **Done** test, and every [tier 1 and tier 2 app](docs/RELEASES.md#apples-bundled-apps) passes its check.
- The public interface is frozen. Upgrading from one beta to the next keeps user data.
- Regression tests run automatically on every merge.
- The login screen and greeter have had a security review, since they handle passwords.
- Tested on several real machines, including Intel and AMD graphics and a laptop with a battery.
- User documentation covers installing, upgrading and reporting bugs.

### Release candidate and 1.0.0

A release candidate has no known release blockers and passes `just vm-test suite` repeatedly. Then it soaks, for example through a few weeks of daily use by the developers, without a new blocker. 1.0.0 is the last release candidate, unchanged.

### After 1.0

| Version bump | When |
| --- | --- |
| Patch (`1.0.1`) | Bug fixes, and support for a macOS point update. |
| Minor (`1.1.0`) | New goals such as GPU acceleration or the boot screen, new tier 2 apps, new Linux distributions. |
| Major (`2.0.0`) | Dropping or replacing a supported macOS release, an incompatible change to the configuration or commands, or dropping a Debian release. |

Each step of [goal 20](https://github.com/SugarplumProject/sugarplum/issues/20) drops the previous macOS release, so each step is a major version. On the ARM64 line that means about one major version a year, following Apple's release cycle.


## Reliable startup

[Checkpoint 47](docs/archive/checkpoints.md#private-shared-cache-reservation-on-the-debian-13-vm) verified the loader patch with 500 cache starts. [Checkpoint 48](docs/archive/checkpoints.md#startup-timing-on-the-debian-13-vm) showed that the `326×215` frame precedes the full keypad during normal startup. Keep the `232×321` frame and arithmetic checks.

To accept startup reliability, run `just vm-test suite` after staging ([not a routine regression check](AGENTS.md#vm-test-constraints)). Require ten consecutive standalone and ten paired native passes, then one German layout pass on the same build, all without retries. Inspect the screenshots and stock dyld mtimes. The [runner](harness/tests/sugarplum-vm-native-events.sh) captures slow launches at 12 seconds and uses [host thermal readings](harness/README.md) to extend the startup deadline. For failures compare the attempt’s app, SkyLight and compositor logs, screenshot and any live thread sample before changing the runtime.

### Regression checks

On the [configured VM](HANDOFF.md#active-runtime-workflow), run `just vm-test` for the native pair. It builds and copies whatever is out of date first ([how](harness/README.md#current-binaries)). Use `just vm-test calculator` or `just vm-test layout-de` for individual controls with host telemetry.

| Runner setting | Inspect the result |
| --- | --- |
| `MODE=calculator` | Full keypad, Calculator menu and 5 (`dist/logs/debian13-vm/mldr-region-calculator-20261211.png`) |
| Default native pair | Type in TextEdit, resize and close it, then return to Calculator and get 5 (`dist/logs/debian13-vm/mldr-region-paired-calculator-return-20261211.png`). |
| `MODE=layout-de` | TextEdit shows German key mapping (`dist/logs/debian13-vm/mldr-region-layout-de-typed-20261211.png`), including `qwertz y"`. The run fails unless TextEdit sent WindowServer a German layout and shows that text. |

Keep the controls green at every milestone. Follow [AGENTS.md](AGENTS.md) for build checks, isolation and cleanup. Compare stock dyld mtime before and after every run. Save logs and screenshots in VM evidence and name them in the issue. Keep Apple media local.
