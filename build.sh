#!/usr/bin/env bash
# build.sh — End-to-end kernel build for linux-dgx-spark
#
# Downloads sources on the host (reliable networking), then runs the kernel
# config generation and package build inside a native aarch64 container.
#
# Usage:
#   ./build.sh              # full build of the 4K kernel and headers (default)
#   ./build.sh download     # only download sources to cache/
#   ./build.sh config       # download + container + generate both kernel configs
#   ./build.sh pkg          # package using existing configs
#   ./build.sh -f           # force rebuild (overwrite existing packages)
#   ./build.sh -p 64k       # build the 64K page-size variant (linux-dgx-spark-64k)
#   ./build.sh -p both      # build 4K, then 64K, with headers for each
#
# Prerequisites: Docker (with linux/arm64 support, e.g. Apple Silicon)

set -euo pipefail

IMAGE_NAME="dgx-spark-builder"
PLATFORM="linux/arm64"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CACHE_DIR="${REPO_DIR}/cache"
FORCE=""
PAGESIZE="4k"

source "${REPO_DIR}/configs/version.env"
LAUNCHPAD_PKG="linux-nvidia-${_kver_series}"
SOURCE_VER="${_kernelver}-${_ubuntupkg}"
ORIG_TAR="${LAUNCHPAD_PKG}_${_kernelver}.orig.tar.gz"
DIFF_GZ="${LAUNCHPAD_PKG}_${SOURCE_VER}.diff.gz"
LAUNCHPAD_BASE="https://launchpad.net/ubuntu/+archive/primary/+sourcefiles/${LAUNCHPAD_PKG}/${SOURCE_VER}"

# Parse flags
while getopts "fp:" opt; do
  case "$opt" in
    f) FORCE="-f" ;;
    p) PAGESIZE="$OPTARG" ;;
    *) echo "Usage: $0 [-f] [-p 4k|64k|both] [all|config|pkg|download]"; exit 1 ;;
  esac
done
shift $((OPTIND - 1))

case "$PAGESIZE" in
  4k|64k|both) ;;
  *) echo "ERROR: -p must be 4k, 64k, or both (got: ${PAGESIZE})" >&2; exit 1 ;;
esac

# ── Helpers ──────────────────────────────────────────────────────────────────

log()  { echo "==> $*"; }
die()  { echo "ERROR: $*" >&2; exit 1; }

HOST_UID="$(id -u)"
HOST_GID="$(id -g)"

docker_run() {
  docker run \
    --platform "$PLATFORM" \
    --rm \
    -e HOST_UID="$HOST_UID" \
    -e HOST_GID="$HOST_GID" \
    -e FORCE="$FORCE" \
    -e _PAGESIZE="$PAGESIZE" \
    -v "${REPO_DIR}":/build \
    -v dgx-spark-builddir:/tmp/makepkg \
    -w /build \
    "$IMAGE_NAME" \
    bash -lc "$1"
}

# ── Steps ────────────────────────────────────────────────────────────────────

download_sources() {
  mkdir -p "$CACHE_DIR"

  log "NVIDIA source: ${LAUNCHPAD_PKG} ${SOURCE_VER}"

  if [[ ! -f "${CACHE_DIR}/${ORIG_TAR}" ]]; then
    log "Downloading ${ORIG_TAR}..."
    curl -fL --retry 3 --retry-delay 5 -o "${CACHE_DIR}/${ORIG_TAR}" "${LAUNCHPAD_BASE}/${ORIG_TAR}"
  else
    log "Using cached ${ORIG_TAR}"
  fi

  if [[ ! -f "${CACHE_DIR}/${DIFF_GZ}" ]]; then
    log "Downloading ${DIFF_GZ}..."
    curl -fL --retry 3 --retry-delay 5 -o "${CACHE_DIR}/${DIFF_GZ}" "${LAUNCHPAD_BASE}/${DIFF_GZ}"
  else
    log "Using cached ${DIFF_GZ}"
  fi

  log "All sources ready in cache/"
}

build_container() {
  log "Building container image: ${IMAGE_NAME}"
  docker build --platform "$PLATFORM" -t "$IMAGE_NAME" "$REPO_DIR"
}

gen_config() {
  if [[ ! -f "${CACHE_DIR}/${ORIG_TAR}" || ! -f "${CACHE_DIR}/${DIFF_GZ}" ]]; then
    die "cache/ not populated — run './build.sh download' first"
  fi
  log "Generating kernel configs from NVIDIA annotations..."
  docker_run "
    set -e
    bash ./scripts/gen-config.sh --cache-dir /build/cache
    chown \${HOST_UID}:\${HOST_GID} /build/configs/config.aarch64 /build/configs/config.aarch64-64k 2>/dev/null || true
  "
  log "Configs written to configs/config.aarch64 and configs/config.aarch64-64k"
}

build_packages() {
  if [[ "$PAGESIZE" == "both" ]]; then
    PAGESIZE=4k build_variant
    PAGESIZE=64k build_variant
  else
    build_variant
  fi
}

build_variant() {
  log "Building $PAGESIZE kernel and headers..."
  local _config="${REPO_DIR}/configs/config.aarch64"
  [[ "$PAGESIZE" == "64k" ]] && _config="${REPO_DIR}/configs/config.aarch64-64k"
  if [[ ! -f "$_config" ]]; then
    die "${_config} not found — run './build.sh config' first"
  fi

  # Source version metadata to locate the source tree
  source "${REPO_DIR}/configs/version.env"
  local _srcver="linux-${_kver_series}"
  # BUILDDIR subdir is keyed on pkgbase, so 4k and 64k variants keep
  # separate build trees and are independently incremental.
  local _pagesuffix=""
  [[ "$PAGESIZE" == "64k" ]] && _pagesuffix="-64k"
  local _pkgbase="linux-dgx-spark${_pagesuffix}"
  local _prepared="/tmp/makepkg/${_pkgbase}/src/${_srcver}/version"
  local _config_container="/build/configs/config.aarch64"
  [[ "$PAGESIZE" == "64k" ]] && _config_container="/build/configs/config.aarch64-64k"
  local _prepare_inputs="${_config_container} /build/configs/version.env /build/PKGBUILD /build/scripts/config-overrides.sh /build/patches"
  local _patch
  for _patch in "${REPO_DIR}"/patches/*.patch; do
    [[ -f "$_patch" ]] || continue
    _prepare_inputs="${_prepare_inputs} /build/patches/${_patch##*/}"
  done

  # SRCDEST: keep downloaded sources on the bind mount (cache-friendly, no re-download)
  # BUILDDIR: extract + compile on container-local ext4 (case-sensitive — macOS
  # can't handle xt_HL.c vs xt_hl.c coexisting in the same directory)
  #
  # If the source tree is already prepared and the config/build inputs are
  # unchanged, skip extraction with -e for fast incremental rebuilds.
  # To force a clean build: docker volume rm dgx-spark-builddir
  docker_run "
    set -e
    sudo chown -R builder:builder /build /tmp/makepkg
    _needs_prepare=0
    for _input in ${_prepare_inputs}; do
      if [[ \${_input} -nt ${_prepared} ]]; then
        _needs_prepare=1
        break
      fi
    done
    if [[ -f ${_prepared} && \${_needs_prepare} -eq 0 ]]; then
      echo '==> Source tree already prepared, incremental build (-e)'
      SRCDEST=/build/cache BUILDDIR=/tmp/makepkg makepkg -e -s --noconfirm ${FORCE}
    else
      echo '==> Fresh build (extract + prepare + build)'
      SRCDEST=/build/cache BUILDDIR=/tmp/makepkg makepkg -s --noconfirm ${FORCE}
    fi
    cp /tmp/makepkg/*.pkg.tar.* /build/ 2>/dev/null || true
    sudo chown \${HOST_UID}:\${HOST_GID} /build/*.pkg.tar.* 2>/dev/null || true
  "
  log "Done! Packages:"
  ls -1 "${REPO_DIR}/${_pkgbase}"-*.pkg.tar.* 2>/dev/null || echo "  (no packages found — check build output above)"
}

# ── Main ─────────────────────────────────────────────────────────────────────

cmd="${1:-all}"

case "$cmd" in
  download)
    download_sources
    ;;
  config)
    download_sources
    build_container
    gen_config
    ;;
  pkg)
    build_container
    build_packages
    ;;
  all)
    download_sources
    build_container
    gen_config
    build_packages
    ;;
  *)
    echo "Usage: $0 [-f] [-p 4k|64k|both] [all|config|pkg|download]"
    exit 1
    ;;
esac
