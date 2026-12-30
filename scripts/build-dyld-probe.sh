#!/usr/bin/env bash
# build-dyld-probe.sh - build the experimental dyld (dist/dyld-cache-probe) and its libdyld (dist/libdyld-cache-probe.dylib)
# on the Mac.
# Runs container/build-dyld-probe-inner.sh in the cross-build container against the volumes that `just build-darling` filled:
# aqua4darling-src, aqua4darling-ccache and the build volume of a Darling for /opt/sugarplum/current. It builds the commit of our
# dyld fork that the submodule darling-dyld pins: only the targets `system_loader` and `system_dyld`, not all of Darling, and
# restores the dyld sources afterwards. Skips when both files exist unless --force.
# Deploy the result only into an isolated prefix, never over the stock files.
set -Eeuo pipefail

IMAGE="sugarplum/cross-build:debian13"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
DIST="$REPO_DIR/dist"
# cross-build-darling.sh names it after --prefix, which `just build-darling` sets.
BUILD_VOLUME=aqua4darling-build-opt-sugarplum-current
FILES=(dyld-cache-probe libdyld-cache-probe.dylib)

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf '[%s] ERROR: %s\n' "$(date +%H:%M:%S)" "$*" >&2; exit 1; }

force=0
case ${1:-} in
  "") ;;
  --force) force=1 ;;
  -h|--help) echo "Usage: ${0##*/} [--force]  (see the header comment)"; exit 0 ;;
  *) die "unknown option: $1" ;;
esac

if [[ -s "$DIST/${FILES[0]}" && -s "$DIST/${FILES[1]}" && "$force" -eq 0 ]]; then
  log "${FILES[*]} exist in $DIST; use --force to rebuild"
  exit 0
fi

darling="$("$SCRIPT_DIR/submodule-pin.sh" darling)"
probe="$("$SCRIPT_DIR/submodule-pin.sh" darling-dyld)"
url="$("$SCRIPT_DIR/submodule-pin.sh" darling-dyld url)"

command -v docker >/dev/null 2>&1 || die "docker not found"
docker info >/dev/null 2>&1 || die "docker daemon not reachable"
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE is missing; run just build-darling once"
for volume in aqua4darling-src "$BUILD_VOLUME" aqua4darling-ccache; do
  docker volume inspect "$volume" >/dev/null 2>&1 \
    || die "docker volume $volume is missing; run just build-darling first, which makes it"
done

work="$(mktemp -d "$REPO_DIR/dist/.dyld-probe.XXXXXX")"
trap 'rm -rf "$work"' EXIT

log "building the dyld cache probe $probe in $IMAGE"
# ZERO_AR_DATE: the linker puts no object file times in the output, so the same sources give the same file. Another hash would
# have runtime/prefix.sh assemble every prefix again.
docker run --rm --platform linux/arm64 -e ZERO_AR_DATE=1 \
  -v aqua4darling-src:/work/darling \
  -v "$BUILD_VOLUME:/work/build" \
  -v aqua4darling-ccache:/root/.ccache \
  -v "$SCRIPT_DIR/container:/scripts:ro" \
  -v "$work:/out" \
  "$IMAGE" bash /scripts/build-dyld-probe-inner.sh /work/darling /work/build /out "$darling" "$probe" "$url"

for file in "${FILES[@]}"; do [[ -s "$work/$file" ]] || die "the container produced no $file"; done
for file in "${FILES[@]}"; do
  chmod 0755 "$work/$file"
  mv -f "$work/$file" "$DIST/$file"
  log "wrote $DIST/$file ($(wc -c <"$DIST/$file" | tr -d ' ') bytes)"
done
