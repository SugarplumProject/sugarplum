# AGENTS.md

Guidance for coding agents working on Sugarplum.

## Start Here & Project Goal

- Read [`HANDOFF.md`](HANDOFF.md) first for what runs, the VM and the commands, [`ROADMAP.md`](ROADMAP.md) for the vision, the release stages and [where everything else is](ROADMAP.md), and [`ANALYSIS.md`](docs/analysis/ANALYSIS.md) for overall architecture context.
- **Objective**: Run unmodified Apple macOS Big Sur 11.7.11 (`20G1443`, Intel `x86_64`) desktop apps (`Calculator.app` first, then `Finder`, `Dock`, etc.) through Apple's frameworks on [our fork of Darling](https://github.com/SugarplumProject/darling/tree/sugarplum), at the commit pinned in `darling`, on Linux (`Debian 13` `x86_64`), backed by a native Wayland compositor daemon without X11/Xephyr.
- **Working control**: Original Big Sur Calculator displays `5` after `2 + 3 =` on the Debian 13 VM with Apple AppKit and native Wayland. Preserve the [standalone control](docs/archive/checkpoints.md#big-sur-calculator-on-the-debian-13-vm) and the [paired workflow](docs/archive/checkpoints.md#paired-startup-lock-cycle-on-the-debian-13-vm).

## Agent Roles (Orchestrator / Coder)

- **Orchestrator**: does research, writes the spec, runs VM tests, and reviews results against [`HANDOFF.md`](HANDOFF.md). It owns evidence, issues and handoff updates.
- **Coder**: writes the project code (Rust crates, overlays, harness scripts) to the orchestrator's spec. It follows every build, verification, dependency, and harness convention in this file and [`docs/RUST_STYLE.md`](https://github.com/SugarplumProject/rust/blob/main/docs/RUST_STYLE.md).
- **Pick the roles by the model running the session**:
  - **Claude models**: see [`CLAUDE.md`](CLAUDE.md).
  - **GPT 6.3 Astra** is the main session: it acts as orchestrator, and **GPT 6.2 Sol** acts as coder.
  - **GPT 6.2 Sol** is the main session: it is the coder and writes code inline.
  - **Any other model**: write code inline unless the user assigns roles.
- **Small tasks need no coder**: if writing the spec would take about as much work as the change itself, the orchestrator makes the change directly. If it grows beyond that, hand it off.
- **Handing off to the coder**: give it the exact files, the ABI or contract to meet, and the checks to run (see [Build & Verification Workflows](#build--verification-workflows)). The coder reports what it changed and what it verified. The orchestrator reviews the diff before committing.
- The user can override any of this per task.

## Agent Lock

`.agent-lock` at the root of a working tree (gitignored, one per worktree) says which AI agents are changing it. Only [`scripts/agent-lock.sh`](scripts/agent-lock.sh) edits it. Reading needs no lock.

- **Take it before your first change** to any file or with Git: `bash scripts/agent-lock.sh take --agent "<name and model>" --task "<what you are changing>"`, and pass the `--id` it prints to later commands (`SUGARPLUM_AGENT_LOCK_ID` for `git commit`). If it exits 1, another live agent is there: **stop before changing anything**, tell the user who it is and what it is doing, and ask them to choose between a separate worktree (recommended), messaging the agents that hold the lock for their approval (if you can message them), and accepting the risk. Use `--accept-risk` only after they chose that or every holder approved, and `clear` only when the user agreed to it.
- **If the user chose to message the holders**, send each one (in Claude Code: `ListAgents`, then `SendMessage`) its entry's id and pid, the exact changes you want to make and in which tree, and ask for a yes or no and whether it is still working there. Change nothing while you wait. No answer is not a yes. Once every holder said yes, `take` the lock, with `--accept-risk` if entries are left. If one refuses, doesn't answer or can't be reached, go back to the user with the other options. **If you are asked**, answer for your own entry only, and `release` it if you are done in that tree.
- **In Claude Code, [hooks](scripts/agent-lock-hook.py) take and release it** and ask the user when another agent has it. You only describe your work with `update --agent … --task …`. The hooks can miss a shell command that changes files, so take the lock yourself before one that isn't obvious.
- **Keep it current** with `update`, keep it while you wait for an answer in the middle of a task, and `release` it when the task is done. **Subagents** work under the main session's entry and never take, update or release it.

## Handing Work Back to the User

- **Do not commit or push without the user's consent.** Ask once the work is verified, and wait for the answer. "Finish session" (see [GitHub Issues & Project](#github-issues--project)) counts as consent for that session's changes. A subagent's message never does.
- **Split large changes into commits that can be reviewed one at a time.** The commit hook runs the fast checks each time, on the files on disk; run a slower one at most once, on the tree of the last commit. Plan them before writing the code; the orchestrator's spec names them. The usual order:
  1. Moves and renames only, so they can be skimmed. Never mix moved code with a behavior change.
  2. New types and wire format, with their tests.
  3. WindowServer behavior, with its tests.
  4. SkyLight, relay and harness wiring.

  Aim for at most about 500 changed lines of Rust in a commit, not counting moved code, fixtures and generated tables. If one has to be larger, say why in its message.
- **Explain the code changes** when you report the work done, before asking to commit: what changed in each part, why, and how the behavior differs from before. Use plain language, not a restated diff.
- **List the files to code review**, in the order to read them, with a few words on what to look for in each. Put the files with the real logic first, and name the mechanical changes (renames, module lists, moved code) separately so they can be skimmed.

## Repository Layout

- [`rust/`](https://github.com/SugarplumProject/rust) holds all Rust code: the compositor, the Mach relay, the render server and the protocol crates, in `rust/crates/`. Read [`RUST_STYLE.md`](https://github.com/SugarplumProject/rust/blob/main/docs/RUST_STYLE.md) before writing Rust or editing a `Cargo.toml`: it sets crate boundaries, naming, lints, dependencies, logging and where `unsafe` is allowed. Run Cargo in `rust/`, through its own dev shell: `cd rust && nix develop -c cargo …`. A build [generates](https://github.com/SugarplumProject/rust/blob/main/README.md#generated-code) the declarations of the messages and their documentation from `skylight-protocol`. They are never committed.
- [`flake.nix`](flake.nix) — Nix dev shell of the harness and the Darling builds (`nix develop`, macOS keeps Apple's clang/`ar`/`otool`); `.envrc` runs `use flake`. Rust and its tools are in `rust/`'s flake, and the `just` recipes here call it.
- [`rust/crates/render-server/`](https://github.com/SugarplumProject/rust/blob/main/crates/render-server/src/main.rs) runs Apple's CoreAnimation render server inside Darling and draws the windows of every app. When it stops, the compositor ends the session.
- `just extract-media` ([`harness/tools/media.sh`](harness/tools/media.sh)) — Extracts what we use of Big Sur `20G1443` from the installer into `media/20G1443` with `sugarplum extract`: the shared cache, daemons, apps and resources that [`big_sur.rs`](https://github.com/SugarplumProject/rust/blob/main/crates/installer/apple-media/src/release/big_sur.rs) lists. `just vm-bootstrap` ([`harness/vm/vm-bootstrap.sh`](harness/vm/vm-bootstrap.sh)) sets up a clean VM from the installer and the Darling archive; Every VM run and `just deploy` install the tree in `/opt/sugarplum`, with a read-only [system image](runtime/README.md#the-system-image) made by [`runtime/image.py`](runtime/image.py). [`runtime/prefix.sh`](runtime/prefix.sh) makes the prefixes on it, never from another prefix.
- [`compat/`](https://github.com/SugarplumProject/compat/blob/main/README.md) holds the small libraries (`src/`) and the stand-ins and shims (`shims/`) that get Big Sur's binaries running on Darling. The test programs are in `harness/probes/`. [`runtime/`](runtime/README.md) holds the scripts of the desktop session: the installer, the SDDM launcher and what gets a user's prefix ready. The harness runs the same scripts, so nothing in there may name the harness or a user. [`packaging/`](docs/PACKAGE.md) has the Debian package that brings all of it to users. `just build-package` fails if anything of Apple's is in it: never allow a file there without asking the user.
- **Submodules** (the [Darling forks](#darling-changes) are apart): `rust/`, `compat/`, [`skylight-protocol/`](https://github.com/SugarplumProject/skylight-protocol) (definitions of WindowServer's Mach messages, as data) and [`macos-internals/`](https://github.com/SugarplumProject/macos-internals) (a book about the macOS desktop, and the queue of findings for it) are repositories of their own, pinned here. Each builds and checks without the others, but `macos-internals` has `skylight-protocol` as a submodule of its own. [`skylight-idl`](https://github.com/SugarplumProject/skylight-idl), the language of the definitions and the tool that checks them, compares them with recordings and makes the reference of the book from them, is no submodule: the `flake.lock` of `skylight-protocol` and `macos-internals` pins the tool, and `rust` pins the library in `Cargo.toml` and `Cargo.lock`. Get them with `git submodule update --init`, also in a new worktree, and then `git -C macos-internals submodule update --init`.
  - To change one, work on its `main` branch in the submodule folder, and commit and push it **before** the commit here that moves the pin. CI checks a push straight to `main` only afterwards, so run `just check` there first. The rules on consent and the agent lock cover them too: the lock of this working tree covers its submodules, and the hooks take it for changes inside them. Run `just install-git-hooks` once per clone.
  - A change to several repositories is one commit in each, with the same `Refs SugarplumProject/sugarplum#N`. If a push to a submodule fails, don't push the pin.
  - Name issues in full in their files and commit messages (`SugarplumProject/sugarplum#128`). Issues exist only in this repository.
  - Link to their files with web links, because GitHub does not follow relative links into a submodule.
- **Gitignored (never commit)**: `media/`, `logs/`, `*.pkg`, `*.dmg`, `*.ota.zip`, `*.xwd`, `*.shm`, `*.sock`, `**/target/`, `dist/windowserver/`, `dist/overlays/`, `dist/mach-o/`, `dist/probes/`, `dist/apple-lsd/`, `dist/sugarplum/`, `dist/packages/`, `dist/darling/`, `dist/dyld-cache-probe`, `dist/libdyld-cache-probe.dylib`, `dist/mldr/`, `dist/logs/`, `dist/*.tar.zst`, `__pycache__/`.

## Build & Verification Workflows

**Git hooks and CI run the offline checks**, in all five repositories. `just install-git-hooks` turns the hooks on.

- **At each commit** the hook runs `just check-commit` of that repository, which takes seconds: links, formatting, manifests, definitions, shellcheck, self-tests. **A push of `rust`** from macOS runs Clippy for the crates that build there. Fix what they report; `--no-verify` is for the user.
- **CI** runs the full checks on every pull request and push to `main`, with the compositor's Clippy and tests on Linux. If only documentation changed, `sugarplum`, `rust` and `compat` check just the links (and the pins). So don't run the full set by hand before each commit, but **look at CI after pushing** (`gh pr checks`) and fix what it finds. The check of the pins fails until the submodules' pull requests are merged and it is run again.
- **For an answer sooner**, run the check of what you changed: `just clippy` or `just test` in `rust/` for the crates that build on macOS, and `just build-windowserver --check` here for the compositor or a crate it builds with (`sugarplum-windowserver`, `sugarplum-windowserver-base`, `sugarplum-keyboard`, the `sugarplum-skylight-protocol` crates, `sugarplum-models`, `sugarplum-env`, `sugarplum-paths`, `sugarplum-ipc`, `sugarplum-logging`).

1. **Offline Checks (run locally on macOS)**:
   ```bash
   just check
   ```
   - Runs each submodule's own `just check` and this repository's checks. `just check-quick` leaves out Clippy, the Cargo tests and rustdoc, for changes that touch no Rust code.
   - `rust/`: `cargo fmt --all -- --check`, `cargo clippy` (`-D warnings`), `cargo test` and `cargo doc` (`-D warnings`) for macOS-buildable crates, the Mach relay's `relay` test again as a native build (the run that counts leaked port names), `check-cargo-manifests.py` and `check-mig-docs.py`. `compat/`: shellcheck and a build. All: `just check-links` (local Markdown links and heading anchors, with [lychee](https://github.com/lycheeverse/lychee) from the dev shell).
   - Here (`just check-here`): the self-tests of the Python tools, and the offline tests of the harness and `scripts/`, four at a time. They need Bash 5. `check-protocol-pin.sh` is one of them: the definitions that the Rust code is generated from and tested with, from `rust/flake.lock`, have to be the ones pinned here.

2. **Mach-O Files (run locally on macOS)**:
   ```bash
   just build-overlays
   cd rust && nix develop -c cargo test --target x86_64-apple-darwin -p sugarplum-render-server -p sugarplum-presenter -p sugarplum-sys
   ```
   - The tests run under Rosetta. If GNU binutils precedes Apple's tools in `PATH`, set `AR=/Library/Developer/CommandLineTools/usr/bin/ar`.
   - It runs one script for each part, and each writes its own directory: [`compat/build-overlays.sh`](https://github.com/SugarplumProject/compat/blob/main/build-overlays.sh) and [`build-finder-compat.sh`](https://github.com/SugarplumProject/compat/blob/main/shims/build-finder-compat.sh) (`dist/overlays/`), [`rust/scripts/build-mach-o.sh`](https://github.com/SugarplumProject/rust/blob/main/scripts/build-mach-o.sh) (the Mach relay and the render server, `dist/mach-o/`) and [`harness/probes/build.sh`](harness/probes/build.sh) (the test programs, `dist/probes/`). The other shims go with Apple's files, so only `just vm-stage` and `just vm-test` build them ([how](https://github.com/SugarplumProject/compat/blob/main/README.md)).
   - All compile with `-arch x86_64 -mmacosx-version-min=11.0 -Wl,-no_fixup_chains`.
   - **Verify every rebuild**:
     - `LC_DYLD_INFO_ONLY` is present and `LC_DYLD_CHAINED_FIXUPS` is **absent** (`otool -l`) in every library and program they build; the scripts fail otherwise. Darling's pinned `dyld` fails on chained fixups.
     - Check the ABI of a symbol to interpose against Big Sur `dyld_shared_cache_x86_64` before implementing (return and out-pointer widths like 1-byte `uint8_t *` vs 4-byte `int32_t *` matter).

3. **Smithay Nested Wayland Compositor (`sugarplum-windowserver`)**:
   ```bash
   just build-windowserver
   ```
   - After changing the compositor, also run it with `--check` (Linux Clippy, rustdoc and test binaries) or `--test` (`just test-linux`: the same, then every test binary in a `linux/amd64` container, nonzero exit on a failure); `just check` does not build that crate, but CI does.

4. **Experimental `dyld-cache-probe`**:
   - Rebuilt with its libdyld via `just build-dyld-probe` ([`scripts/build-dyld-probe.sh`](scripts/build-dyld-probe.sh), which builds the pinned commit of `darling-dyld` in the Darling volumes).
   - It takes the place of Darling's dyld in the system image ([`image.manifest`](runtime/image.manifest)), and never in `/usr/local/libexec/darling`.

## Wayland & IPC / SHM Contract

- **State ownership**: state that more than one process can see or change (window list and geometry, stacking, Spaces, pointer, modifiers, display configuration, menu bar layout) belongs in WindowServer (`sugarplum-windowserver-base`). SkyLight may cache it but not decide it. If the protocol can't carry it yet, extend the protocol; if that is too big for the task, say so and record the shortcut in an issue instead of adding it silently.
- **Wire format, paths and pixels**: read [`docs/IPC_CONTRACT.md`](https://github.com/SugarplumProject/rust/blob/main/docs/IPC_CONTRACT.md) before changing frames, sockets, shared memory, runtime paths, pixel formats or who presents frames. Resolve every runtime path through [`sugarplum-paths`](https://github.com/SugarplumProject/rust/blob/main/crates/paths/src/lib.rs).

## VM Test Constraints

**Read [`docs/VM_TESTING.md`](docs/VM_TESTING.md) before any VM run**: launch commands, the DRM backend, thermal checks, garbage collection and the required Big Sur AppKit settings.

- **Current binaries**: `just vm-test` builds and stages what is out of date and fails a run on any other binary ([how](harness/README.md#current-binaries)). Do not copy binaries to the VM by hand; quote the run's `BINARIES` line with its result.
- **Native Wayland only**: never X11 or Xephyr. DRM runs must restore KDE's VT on every exit path.
- **Match the VM run to the change**: run the smallest set of `just vm-test` modes that exercises what changed. Do not run `suite` as a routine check before committing or handing off.
  - Docs, comments, or Mac-side or offline-testable harness changes: no VM run. Run the offline checks.
  - Changes confined to one app's runner or overlay (for example Finder): that app's mode only.
  - Shared runtime changes (the render server, the Mach relay, launchservicesd, compositor, dyld probe): one `paired` run. Add `calculator` or `layout-de` only if the change touches standalone launch or keyboard layout.
  - `suite`: only when the user asks for it, or to accept a change meant to improve startup reliability (see [`ROADMAP.md`](ROADMAP.md)). Do not repeat it on a build that already passed.
  - Say which modes ran. A single pass shows that the change works, not that startup is reliable.
- **No run may change the system image**: the runners compare the mtime of its dyld (`Stock dyld mtime`) before and after the test. Check that line, and never change a file in `/opt/sugarplum/images` or `/usr/local/libexec/darling` by hand.
- Keep probes bounded and clean up their background processes and sockets.
- **Collect VM garbage** with [`sugarplum-vm-gc.sh`](harness/tests/sugarplum-vm-gc.sh) after a task's VM runs, and before a run if the VM has under 10 GB free. Check its list before adding `--apply`.
- **Check the host's thermal state** with [`harness/host-thermal.sh`](harness/vm/host-thermal.sh) before a run. **Do not write your own thermal check or sampler.** Run at `nominal` or `fair`; at `serious` or `critical`, use `--wait`, record the state with the result, and rerun after the host cools before concluding a regression or a fix.
- **Isolation**: Keep all experimental binaries, frameworks, resources (`Resources -> Versions/Current/Resources` symlinks), and logs inside `$DPREFIX` and `~/sugarplum-work/`. The exceptions are `/opt/sugarplum`, which only [`install.sh`](runtime/install.sh) changes, and each user's prefix in their home ([places](runtime/README.md#installed-places)). Never change or delete `prefix-apple-desktop`: it has the user's files.
- Never set `OBJC_DISABLE_TAGGED_POINTERS`.
- **Development VMs**: a Debian 13 VM for Darling runs (the default) and an x86_64 Big Sur VM with SIP and AMFI off for reference and debugging. Their folders, SSH endpoints and logins are in the gitignored `DEVELOPMENT_VM.md` and `.env`; select one with `SUGARPLUM_HARNESS_VM` or `--vm` (see [`harness/README.md`](harness/README.md)). Never commit VM credentials.

## Replacing Apple Components

- **Try Apple's binary first.** Before writing a replacement for an Apple daemon, framework or app, run Apple's own from the Big Sur media in an isolated prefix. If `media/` does not have it (standalone daemons are not in the dyld shared cache), add a rule and its pin to a tree in [`big_sur.rs`](https://github.com/SugarplumProject/rust/blob/main/crates/installer/apple-media/src/release/big_sur.rs), to `EXTRAS` while only the harness uses it, then remove `media/20G1443` and run `just extract-media` again.
- **Record what blocks it** in its issue. If you write a replacement, note which blockers it avoids, and try Apple's again once they are cleared.

## Darling Changes

Sugarplum runs Apple's own frameworks and apps on Darling's runtime. Darling work is in scope only where that path needs it. Keep our changes small and temporary, because every one makes each Darling rebase more expensive. They are commits in our forks, one per fix, pinned here in `darling` and `darling-dyld`. Both folders stay empty: the build fetches the pinned commits. Read [`docs/DARLING_FORKS.md`](docs/DARLING_FORKS.md) before you change a fork or move a pin.

- **In scope**: a Darling bug or gap that stops Apple's binaries in one of our runners, such as the `mldr` loader, darlingserver, kernel emulation or system daemons like `iokitd`. Every fix in the forks is like this.
- **Out of scope**: Darling's own replacements for Apple frameworks and apps that this project bypasses: its Cocotron-based AppKit, stub SkyLight, Finder, System Preferences and X11/Wayland window path. If Darling's version of a library loads where Apple's should, fix the image list ([`calculator-boundary-selection.txt`](config/cache-allowlists/calculator-boundary-selection.txt) or an app's own list), not Darling.
- **Deciding where a fix goes**, in order:
  1. If it can be done outside Darling, do it there: an overlay library, one of our Rust services, an inserted library or the harness. This is why an inserted library ([`system_gaps.c`](https://github.com/SugarplumProject/compat/blob/main/src/system_gaps.c)), and not a change to Darling, answers the calls that Darling lacks when an app saves over a file.
  2. If it must change Darling's core, add one minimal commit per issue to the fork, and give the reason in its message. Write it so upstream could accept it, offer it upstream, and drop it when a pin bump brings in the fix.
  3. If it is a whole Darling subsystem, such as the ARM64 port, Metal on Vulkan or XPC shared memory, use upstream's work, patch only the blockers our runners hit, and record the dependency in the issue that needs it ("blocked by"). Taking over such a subsystem is a deliberate decision recorded in an issue of its own, made only if upstream stalls and the roadmap cannot move without it.
- **Third-party Mac apps** follow the same rules: a failure in a shared runtime piece our session depends on is in scope, preferably fixed upstream. A failure only in a Darling component we bypass is not.

## Runtime Logging

- Components send the same events to stderr and an append-only file. `SUGARPLUM_LOG` filters both, with `info` as the default. The code conventions are in [`RUST_STYLE.md`](https://github.com/SugarplumProject/rust/blob/main/docs/RUST_STYLE.md#logging).
- WindowServer logs to `$XDG_STATE_HOME/sugarplum/windowserver.log`, and the Mach relay and the render server to `mach-relay.log` and `render-server.log` in the host's `/tmp/sugarplum/logs/`. Override them with `SUGARPLUM_WINDOWSERVER_LOG_FILE`, `SUGARPLUM_MACH_RELAY_LOG_FILE` and `SUGARPLUM_RENDER_SERVER_LOG_FILE`; use the VM harness run directory for explicit overrides.

## GitHub Issues & Project

The public [Sugarplum project](https://github.com/orgs/SugarplumProject/projects/1) and its issues are the only place for status, priority, order, dependencies, goal plans, **Done** tests, bugs and gaps. The orchestrator keeps them current with `gh`.

- **Write each fact once.** Don't repeat an issue's status or plan in a Markdown file; link to the issue. A gap found during work becomes an issue, not a line in the handoff.

- **Issues**: follow [`docs/GITHUB_WORKFLOW.md`](docs/GITHUB_WORKFLOW.md) when you start, file or close one. Close an issue only after its **Done** test is verified.
- **Sessions**: [`/work-session`](.claude/skills/work-session/SKILL.md) takes one issue from the choice to the pull requests, in a worktree and a branch of its own. [`/merge-session`](.claude/skills/merge-session/SKILL.md) merges our finished pull requests in order and cleans up after them. Agents without skills read the file and follow it.
- **"Finish session"**: when the user says this (or something like it) after a task or goal, wrap up: commit (the hooks run the fast checks), push the branch, open the pull requests, wait for CI and fix what it finds, then do the GitHub routine above: open or update the affected issues, milestones and project fields. An issue closes when its pull request is merged. Work that the user wanted directly on `main` is pushed there. Report what was pushed and what changed on GitHub. Never merge a pull request yourself, except in a `/merge-session` that the user started, and only those they approved there.
- Never put Apple files, raw logs or credentials in issues. Ask before deleting issues, milestones, labels, fields or views.

## Tooling & Repo Conventions

- **Remove superseded code paths.** Once the replacement passes the relevant acceptance tests, remove the old implementation in the same change, including any switches, bindings, harness modes and tests used only by that path. Preserve regression coverage for supported behavior and update the active documentation.
- **Environment variables**: name them after whatever reads them. Every variable is listed in [`docs/ENVIRONMENT_VARIABLES.md`](docs/ENVIRONMENT_VARIABLES.md); update it with any change.
  - Read by Darling, including our patches to it: `DARLING_*` (`DARLING_DSMOS_KEY`, `DARLING_DYLD_CACHE_PROBE_IMAGE`).
  - Read by Sugarplum: `SUGARPLUM_<CONSUMER>_*`, where the consumer is `WINDOWSERVER`, `RBS` (the RunningBoard shim), `MACH_RELAY`, `RENDER_SERVER`, `RUNTIME` (the session's scripts in `runtime/`), `SETUP` (the `sugarplum` command), `HARNESS` (`harness/`), `BUILD` (the builds of the Big Sur probe and of the Rust crates) or `CROSS_BUILD` (the Darling cross-build container). A runner that only passes a component's variable through keeps the component's name.
  - Shared by the Rust components: `SUGARPLUM_LOG`, the log filter.
  - Names owned by others stay as they are: `DPREFIX`, `STUB_VERBOSE` (Darling's stock stubs), `DYLD_*`, `XKB_*` and so on.
- **Git on macOS**: Invoke `/Library/Developer/CommandLineTools/usr/bin/git` in agent/sandbox shells if `/usr/bin/git` fails with `xcrun_db` permission errors. Local repo has `commit.gpgsign=false`.
- **Inspecting Big Sur shared cache**:
  - `ipsw dyld symaddr <cache> <symbol>` resolves **one** symbol per invocation (extra symbol arguments are silently ignored).
  - `ipsw dyld disass` only supports `arm64` caches; for `x86_64`, read raw bytes using the `dyld_shared_cache_x86_64` mapping table and disassemble with `/opt/homebrew/opt/binutils/bin/objdump -D -b binary -m i386:x86-64 -M intel --adjust-vma=<vma>`.
- **Harness scripts**: When you write a script during your work that would help automate the workflow later (a VM runner, a sampler, a deploy or log-collection helper), put it in [`harness/`](harness/README.md) rather than leaving it in a scratch directory or only on the VM. Give it a header comment and add a line for it to [`harness/README.md`](harness/README.md), which describes the harness's purpose and every script in it. Do not put VM credentials in committed docs; they belong in `DEVELOPMENT_VM.md`.
- **Documentation integrity**: Save VM probe logs and screenshots locally under gitignored `logs/vm/` (never commit logs or evidence to Git; the owner's one exception is the recorded data in `rust/crates/skylight-protocol/{session,displays,connection}/src/recorded/` and the replay fixtures in `rust/crates/windowserver-base/tests/fixtures/`, tracked in #108; and in public documentation the recorded examples in `skylight-protocol/definitions/` and the screenshots in the book in `macos-internals/`, once they are checked for personal details), record only observed facts, and verify **0 broken local Markdown links** (`just check-links`) before committing.
- **macOS internals notes**: when you learn something about how macOS works that is interesting or likely to help later development, add it to the queue in [`macos-internals/notes/`](https://github.com/SugarplumProject/macos-internals/blob/main/notes/README.md) in the same task, following its README and the [submodule](#repository-layout) rules. The wording can be rough, but the source can't be missing. [`/book-notes`](.claude/skills/book-notes/SKILL.md) works the entries into the book later. This applies to every role; a coder that only reports back passes the finding to the orchestrator.
- **WindowServer protocol reference**: the facts about Big Sur WindowServer's Mach (MIG) messages are in [`skylight-protocol/definitions/`](https://github.com/SugarplumProject/skylight-protocol/blob/main/definitions/README.md), and what our server does with each message is in the [book](https://github.com/SugarplumProject/macos-internals/blob/main/src/reference/overview.md) in `macos-internals`, which is built from them. Whenever we learn more about a message or change how the server handles one, update them in the same task ([how](https://github.com/SugarplumProject/macos-internals/blob/main/src/appendix/contributing.md)), and commit the new pins together with the code. A reply copied from a recording gets a sub-issue under #109, closed once the server generates it and we understand its fields.
- **Are We Desktop Yet?**: when a change affects what a user can do, update [`docs/ARE_WE_DESKTOP_YET.md`](docs/ARE_WE_DESKTOP_YET.md) and its date in the same change. Keep it in plain language and claim only verified behavior. Its headline and "But" line are repeated in [`README.md`](README.md), so change both together. The headline stays "No" until 1.0.
- **Screenshots**: [`README.md`](README.md) shows a short curated list from `docs/screenshots/`. When a user-visible feature starts working or looks clearly different, copy the best real VM capture from `logs/vm/` there (the one exception to not committing evidence), replacing the old image. Use unedited captures without error dialogs, host windows or personal data. A listed feature with no usable capture shows `docs/screenshots/placeholder.svg`; never mock one up.
- **Preventing Markdown bloat**: Keep root docs short and scannable; do not paste raw logs or append chronological histories to them:
  - [`HANDOFF.md`](HANDOFF.md) (~70 short lines): only what somebody needs to resume: what runs, the VM, the build pins, the workflow and the commands. Update it **in place**. Dated results and details worth keeping go to [`docs/archive/checkpoints.md`](docs/archive/checkpoints.md) (the append-only archive), gaps and next steps to issues.
  - [`ROADMAP.md`](ROADMAP.md) (~120-line soft cap): the vision, the first milestones, the release stages and startup acceptance. A goal's plan goes in its issue; app tiers, supported releases and names in [`docs/RELEASES.md`](docs/RELEASES.md).
  - [`AGENTS.md`](AGENTS.md) (~160-line soft cap): keep only current conventions and layout; prune obsolete workarounds as soon as they are resolved.
