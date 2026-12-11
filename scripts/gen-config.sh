#!/usr/bin/env bash
# gen-config.sh
#
# Generate kernel configs from NVIDIA's Debian annotations, then apply the
# Arch/DGX Spark overrides. The source package version is pinned in
# configs/version.env.
#
# Usage:
#   ./scripts/gen-config.sh                        # use ./cache
#   ./scripts/gen-config.sh --cache-dir ./cache    # use downloaded sources
#
# Run inside the Arch aarch64 build container.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$SCRIPT_DIR")"
VERSION_ENV="${REPO_ROOT}/configs/version.env"
if [[ ! -f "$VERSION_ENV" ]]; then
  echo "ERROR: ${VERSION_ENV} is missing — restore the pinned source metadata from git" >&2
  exit 1
fi
source "$VERSION_ENV"
source "${SCRIPT_DIR}/config-overrides.sh"

CACHE_DIR="${REPO_ROOT}/cache"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --cache-dir) CACHE_DIR="$2"; shift 2 ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

_launchpadpkg="linux-nvidia-${_kver_series}"
_sourcever="${_kernelver}-${_ubuntupkg}"
ORIG_TAR="${CACHE_DIR}/${_launchpadpkg}_${_kernelver}.orig.tar.gz"
DIFF_GZ="${CACHE_DIR}/${_launchpadpkg}_${_sourcever}.diff.gz"

if [[ ! -f "$ORIG_TAR" || ! -f "$DIFF_GZ" ]]; then
  echo "ERROR: missing cached sources in ${CACHE_DIR} — run ./build.sh download first" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "==> Extracting ${ORIG_TAR##*/}"
tar xf "$ORIG_TAR" -C "$WORK_DIR"
KSRC="${WORK_DIR}/linux-${_kver_series}"
cd "$KSRC"

echo "==> Removing files the Ubuntu diff will recreate"
grep -B2 '^@@ -0,0 ' <(gzip -dc "$DIFF_GZ") \
  | grep '^+++ ' \
  | sed 's|^+++ [^/]*/||; s/[[:space:]].*//' \
  | sort -u \
  | while read -r f; do
      [[ -n "$f" && -f "$f" ]] && rm -f "$f"
    done || true

echo "==> Applying NVIDIA/Ubuntu patch series"
if ! gzip -dc "$DIFF_GZ" | patch -Np1 --forward; then
  echo "ERROR: failed to apply the NVIDIA/Ubuntu patch series" >&2
  exit 1
fi

ANNOTATIONS="debian.nvidia-${_kver_series}/config/annotations"
if [[ ! -f "$ANNOTATIONS" ]]; then
  echo "ERROR: ${ANNOTATIONS} not found after applying the NVIDIA patch series" >&2
  exit 1
fi

generate_config() {
  local flavour="$1" output="$2"

  echo "==> Generating ${flavour} config"
  python3 debian/scripts/misc/annotations \
    --file "$ANNOTATIONS" \
    --arch arm64 \
    --flavour "$flavour" \
    --export > .config

  apply_arch_config
  make ARCH=arm64 olddefconfig
  if ! cmp -s .config "$output"; then
    cp .config "$output"
  fi
}

generate_config nvidia "${REPO_ROOT}/configs/config.aarch64"
generate_config nvidia-64k "${REPO_ROOT}/configs/config.aarch64-64k"

echo "==> Wrote configs/config.aarch64 and configs/config.aarch64-64k"
