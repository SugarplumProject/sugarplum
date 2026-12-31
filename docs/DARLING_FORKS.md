# Darling forks

Which forks of Darling we have, and how to change them. What belongs in them at all is in [AGENTS.md](../AGENTS.md#darling-changes).

Our changes are commits in our forks, one per fix, on the branch `sugarplum`: our pinned upstream commit plus our fixes. Upstream's default branches stay untouched.

| Fork | Pinned by | Holds |
| --- | --- | --- |
| [`darling`](https://github.com/SugarplumProject/darling/tree/sugarplum) | `darling` here | The `mldr` fixes, and one commit that is ours only: `.gitmodules` with absolute addresses. Every submodule except `libxpc` is at upstream's commit. |
| [`darling-libxpc`](https://github.com/SugarplumProject/darling-libxpc/tree/sugarplum) | `src/external/libxpc` in the `darling` fork | `xpc_shmem_create` shares memory that the caller can only read, as macOS does, instead of returning NULL ([#70](https://github.com/SugarplumProject/sugarplum/issues/70)). Not offered upstream yet. |
| [`darlingserver`](https://github.com/SugarplumProject/darlingserver/tree/sugarplum), [`darling-iokitd`](https://github.com/SugarplumProject/darling-iokitd/tree/sugarplum) | Nothing any more | One fix each, for the Darling that we pinned until December 2026. Upstream has its own now. |
| [`darling-dyld`](https://github.com/SugarplumProject/darling-dyld/tree/cache-probe) | `darling-dyld` here | The experimental dyld and its libdyld, one commit on the branch `cache-probe`. The `darling` fork pins the stock dyld, which must stay stock. |

- **Not checked out**: `darling/` and `darling-dyld/` are empty (`update = none`), because Darling has 186 submodules and file names that collide on a Mac. The pins say what `just build-darling` and `just build-dyld-probe` fetch and build. Make a change in a clone of the fork elsewhere.
- **Changing a fork**: commit on its branch, push it, move the pin in the `darling` fork if it is a submodule there, then move the pin here (`git update-index --cacheinfo 160000,SHA,darling`). `just vm-test` says so if Darling was not built from the pin.
- **Rebasing** onto newer upstream: tag the old tip `sugarplum-YYYYMMDD` and push the tag first, so that every commit we ever pinned stays reachable. Drop the fixes that upstream has. Then check three things that break Big Sur's apps without a failed build:
  - **New libraries in Darling.** Big Sur's code links some libraries weakly or opens them by name, and does without them while Darling has none. Once Darling has one, it is used, and often it does not fit: a class is missing, or a function is a null pointer. Add its path to [`absent-libraries.txt`](https://github.com/SugarplumProject/compat/blob/main/src/absent-libraries.txt), which makes it look absent in our prefixes, or take Apple's through the [image lists](../config/cache-allowlists) if an app needs it.
  - **Pairs from both sides.** A library of Darling's may need functions that Big Sur's version of another one does not have, as `libcommonCrypto` did of `libcorecrypto`. Take both from the same side.
  - **New answers from the kernel emulation.** Apple's code asks what a volume or a file can do, and takes another path when the answer changes. When Darling began to say that every volume finds files by their ID, Finder used IDs for the Linux disk too, whose root Darling can't find by its ID ([`mounted_volumes.c`](https://github.com/SugarplumProject/compat/blob/main/src/mounted_volumes.c)).

## Building

- `just build-darling` builds Darling from the pin into `dist/` (about 50 minutes on the development Mac). It is built for `/opt/sugarplum/current`, the link to the [system image](../runtime/README.md#the-system-image) that is in use: the path is compiled in, and the setuid launcher uses no other. The next `just vm-test` or `just deploy` makes an image with it. When the upstream commit changes, start with an empty build folder: move the contents of the volume `aqua4darling-build-opt-sugarplum-current` aside first. The build does not write its generated wrappers again, and the old ones fail to link. `just build-darling --sync-only` only fetches the sources.
- `just build-dyld-probe` builds the experimental dyld and its libdyld. It checks that its branch starts at the stock dyld commit that Darling pins, so rebase it when that commit moves.
