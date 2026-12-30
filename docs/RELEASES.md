# Apps, releases and maintenance

Which of Apple's apps we support, what happens once the goals are reached, and the project's names. What each release stage needs is in the [roadmap](../ROADMAP.md#release-stages), and the goals are [issues](https://github.com/SugarplumProject/sugarplum/issues?q=is%3Aissue+label%3Agoal).

## Apple's bundled apps

Not every app that ships with macOS is a target. Each bundled app belongs to one of four tiers.

| Tier | Apps | Effort | A regression |
| --- | --- | --- | --- |
| 1. Required | The shell: loginwindow, Finder, Dock, SystemUIServer, ControlCenter, NotificationCenter, System Preferences and Spotlight. The test apps Calculator and TextEdit. | The [goals](https://github.com/orgs/SugarplumProject/projects/1). | Blocks merges and releases. |
| 2. Supported | Preview, Terminal, Activity Monitor, Archive Utility, Screenshot, Console and Font Book. | Planned work with a defined check per app, ranked below the goals and tier 1. A fix in shared runtime ranks higher, because it probably affects tier 1 too. | A bug to fix before the next release. It does not block day-to-day merges. |
| 3. Emergent | Every other bundled app that doesn't need Apple services, such as Safari, QuickTime Player, Notes, Mail, Calendar, Contacts, Photos, Stickies, Dictionary, Chess and Grapher. | None planned. Whatever works because of tiers 1 and 2 works. | Recorded by the smoke test only. |
| 4. Not supported | Apps that need an Apple account (App Store, FaceTime, Messages, Find My, iCloud, Siri), FairPlay DRM (playback in Music, TV and Podcasts) or Mac hardware and disk management (Boot Camp Assistant, Startup Disk, Migration Assistant, the macOS installer, Touch ID, Disk Utility partitioning). | None. | Allowed to fail. |

Tier 2 stays short. [Linux apps](https://github.com/SugarplumProject/sugarplum/issues/9) fill most gaps, such as Firefox for browsing and LibreOffice for documents, so a Mac app earns tier 2 only if it is core to the Mac experience or has no good Linux equivalent. Promoting an app from tier 3 to tier 2 means giving it a defined check and adding it to the regression tests. Safari is the likeliest candidate, but WebKit is a large effort.

Tier 2 checks, first version:

| App | Check |
| --- | --- |
| Preview | Opens a PDF and a PNG. |
| Terminal | Runs a shell and a command. |
| Activity Monitor | Lists running processes. |
| Archive Utility | Unpacks a zip archive. |
| Screenshot | Saves a screenshot of a window. |
| Console | Shows log messages. |
| Font Book | Lists installed fonts. |

**Every tier must fail contained.** Any bundled app may fail to work, but it must not crash or hang the windowserver, the Dock or other apps, and it must quit cleanly.

**Smoke test.** A runner launches each bundled app in turn, checks that it draws a window, quits it and confirms the session is still healthy. Its results go into a compatibility table, which shows each app's tier and status. Add the runner to [`harness/`](../harness/README.md).

## After the goals

### Feature complete

The project is feature complete when every goal's **Done** test passes, `just vm-test suite` passes for each supported setup, the [installer](https://github.com/SugarplumProject/sugarplum/issues/17) works on a clean machine, every [tier 1 and tier 2 app](#apples-bundled-apps) passes its check, and the regression tests run automatically on every merge. From then on the project is in maintenance until the next macOS release.

### Supported releases

Support one macOS release per architecture:

- **x86_64:** Tahoe, permanently. No later macOS has Intel builds, so this line never needs another port.
- **ARM64:** the current macOS release. It moves forward once a year.

Two releases are supported at once only because there are two architectures. During a switch, the outgoing ARM64 release stays supported until the incoming one passes. Running several releases on the same architecture is not planned. SkyLight's private calls change every release, so each extra release adds version branches throughout SkyLight and another full test run.

### Code layout

Keep one `main` branch that builds every supported setup. Most of the project is the same for every release: the windowserver, launchservicesd, the Linux bridges and the installer. Keep the version-specific layer thin, in one module per release: SkyLight's private call signatures, display mode layouts, cache pins and service shims. Choose the module at build time. Do not keep a long-lived branch per release, because the permanent Tahoe line would make every shared fix a cherry-pick between branches that drift further apart each year.

After [goal 29](https://github.com/SugarplumProject/sugarplum/issues/128) this holds for each repository, and the metarepo's `main` pins the combination that builds every supported setup. A port's branch and tag in the [release workflow](#release-workflow) are then made in the metarepo and in each repository the port changes.

### Maintenance

Maintenance covers:

- **Linux updates.** New Debian releases, kernels, Mesa, Smithay, PipeWire and Wayland protocols can break things without any macOS change. The automated tests should catch this on the next merge.
- **Darling updates.** Rebase our Darling changes ([the fork branches](DARLING_FORKS.md)) onto newer Darling from time to time, and upstream them to keep that cheap. A new macOS release may also need a newer Darling, which then becomes part of the port.
- **Point updates.** Follow the current ARM64 release's security updates. Each one means extracting the new media, checking its cache identity and running the paired test and `finder-browse`. Frozen releases stay at their last point release, so network-facing apps such as Safari don't run with known holes.
- **App compatibility.** Keep the [Apple app tiers](#apples-bundled-apps) current through the smoke test. Fix missing calls and services as third-party Mac apps turn them up, within the [Darling scope rules](../AGENTS.md#darling-changes). This work never ends, but it is fixes, not features.

### Release workflow

The example assumes `main` supports Tahoe on x86_64 and macOS 28 on ARM64, and macOS 29 has just been released.

1. **During the beta (optional).** Late in the beta, run a short test of 29 and record the blockers on its issue. Don't fix anything yet, because betas still change.
2. **Get the media.** Download the 29.0 `InstallAssistant.pkg` and extract it with `sugarplum extract`: add the release to [`apple-media`](https://github.com/SugarplumProject/rust/blob/main/crates/installer/apple-media/src/release.rs), as `big_sur.rs` is one, with the files that we use and their pins. Record the build number and the cache identity.
3. **Make a symbol checklist.** Compare the private functions in 28's and 29's caches, especially SkyLight's: what was added, removed or changed size. Keep the script that does this in [`harness/`](../harness/README.md).
4. **Branch.** Create `macos-29` from `main`. Copy the `macos28` module to `macos29` and update its pins. Set up a separate 29 prefix on the ARM64 VM, and leave the 28 prefix as it is.
5. **Port.** On `macos-29`, work in this order: the loader and cache probe, Calculator, the paired test and `finder-browse`, then each reached goal. Fix one demonstrated blocker at a time and record checkpoints in the [archive](archive/checkpoints.md). Merge `main` into `macos-29` regularly so shared fixes arrive there.
6. **Keep 28 supported meanwhile.** 28 stays the ARM64 release, and `main` keeps following its point updates. The port has no deadline.
7. **Switch, around 29.1.** When 29 passes everything 28 did, including `suite`:
   1. Tag the last `main` commit that supports 28 as `macos-28-final`.
   2. Merge `macos-29` into `main` and delete the `macos28` module.
   3. Update [AGENTS.md](../AGENTS.md), [HANDOFF.md](../HANDOFF.md) and the [roadmap](../ROADMAP.md) to name 29 as the target, and make the installer accept 29 media.
   4. Users upgrade by running setup again with the 29 installer, which keeps their data. Anyone who still needs 28 builds from the tag.
8. **After the switch.** Follow 29's point updates, re-extracting, re-pinning and running the paired test and `finder-browse` for each.

The Tahoe line is not affected by any of this. It only has to keep passing its tests on every merge to `main`.

## Names and releases

The project chose the Sugarplum and Mirabelle names on December 13, 2026. Development builds and documentation use Sugarplum.

### Decided

- **Sugarplum** is the desktop environment and the project's name.
- **Mirabelle** is the Linux distribution built around it.
- A new Mirabelle major release goes with a new major macOS release.
- Sugarplum and Mirabelle ship together. Their major numbers need not match, so Sugarplum can make a major release for breaking changes that don't come from a new macOS.
- Mirabelle stays on Debian stable.
- The user provides the decryption key.
- Mirabelle codenames are dog breeds in A to Z order, starting with Akita, and a new cycle starts after Z. Point releases keep the codename. The list is kept out of Git.
- The project stays non-commercial and never distributes Apple's files. Mirabelle asks the user for a legitimate Apple installer: `InstallAssistant.pkg` for Intel, and probably an IPSW for [ARM64](https://github.com/SugarplumProject/sugarplum/issues/21).

### Name checks before release

- Debian 13 already ships a [`sugarplum` spam trap](https://packages.debian.org/en/trixie/sugarplum). So our [Debian package](PACKAGE.md) is `sugarplum-desktop`.
- A preliminary search on December 14, 2026 found [U.S. SUGARPLUM registration 4610398](https://uspto.report/TM/85794707) for Ballet Beauty's instructional dance videos and [EU MIRABELLE filing 019255708](https://www.trademarkelite.com/europe/trademark/trademark-detail/019255708/MIRABELLE) covering financial management software among other goods and services. The owner accepted both names on December 26, 2026 (#26). See the [USPTO search guidance](https://www.uspto.gov/trademarks/search/federal-trademark-searching).
