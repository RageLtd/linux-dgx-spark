# Maintainer: Your Name <your@email.com>
# Contributor: graham33 (nixos-dgx-spark)
#
# Kernel for NVIDIA DGX Spark (GB10 Grace-Blackwell)
# Sources NVIDIA's custom kernel from Launchpad
# Config derived from NVIDIA's Debian annotations.
#
# Build in a native aarch64 environment (e.g. Apple Silicon container).
# Run scripts/gen-config.sh first to generate configs/config.aarch64.

# Pinned source version metadata.
# Provides: _kernelver, _ubuntupkg, _kver_series
_version_env="${startdir:-$(pwd)}/configs/version.env"
if [[ -f "$_version_env" ]]; then
  source "$_version_env"
else
  echo "ERROR: configs/version.env is missing — restore the pinned source metadata from git" >&2
  exit 1
fi

# Page-size variant: 4k (default) or 64k (mirrors RHEL's kernel-64k for GB10 —
# better throughput on Grace unified memory, higher memory overhead, and some
# userspace still assumes 4K pages). Select with: _PAGESIZE=64k (build.sh -p 64k)
_pagesize="${_PAGESIZE:-4k}"
case "$_pagesize" in
  4k)  _pagesuffix="" ;;
  64k) _pagesuffix="-64k" ;;
  *)   echo "ERROR: _PAGESIZE must be 4k or 64k (got: ${_pagesize})" >&2; exit 1 ;;
esac

pkgbase=linux-dgx-spark${_pagesuffix}
pkgname=("${pkgbase}" "${pkgbase}-headers")
pkgver=${_kernelver}.${_ubuntupkg//./_}
pkgver=${pkgver//\~/_}
pkgrel=1
pkgdesc="Linux kernel for NVIDIA DGX Spark (GB10 Grace-Blackwell)${_pagesuffix:+ (64K pages)}"
arch=('aarch64')
url="https://launchpad.net/ubuntu/+source/linux-nvidia-${_kver_series}"
license=('GPL2')
makedepends=(
  'bc'
  'cpio'
  'diffutils'
  'gettext'
  'libelf'
  'openssl'
  'pahole'
  'perl'
  'python'
  'tar'
  'xz'
  'zstd'
)
options=('!strip')

_launchpadpkg="linux-nvidia-${_kver_series}"
_srcname="linux-${_kver_series}"
_orig="${_launchpadpkg}_${_kernelver}.orig.tar.gz"
_diff="${_launchpadpkg}_${_kernelver}-${_ubuntupkg}.diff.gz"

# Source URLs — always use Launchpad for AUR compatibility.
# build.sh sets SRCDEST to use pre-downloaded cache files.
_launchpad_base="https://launchpad.net/ubuntu/+archive/primary/+sourcefiles/${_launchpadpkg}/${_kernelver}-${_ubuntupkg}"

source=(
  "${_launchpad_base}/${_orig}"
  "${_launchpad_base}/${_diff}"
)
sha256sums=(
  'f8d82362396a3a7373c3f6c2ae601e2fcc3d7ed81e03e6e10c76c648a4b52ed0'
  'dbce5f73e6a602d516afd099f2adac20ac6fa1db0e07b4124685d8f8094160c3'
)

prepare() {
  local _config="${startdir}/configs/config.aarch64"
  [[ "$_pagesize" == "64k" ]] && _config="${startdir}/configs/config.aarch64-64k"
  if [[ ! -f "$_config" ]]; then
    error "Missing ${_config} - run scripts/gen-config.sh first"
    exit 1
  fi

  cd "${srcdir}/${_srcname}"

  # Apply the Ubuntu/NVIDIA debian patch series
  # The diff creates new files that may already exist in the upstream
  # tarball (e.g. pinctrl-mt8901.c, version_signature.c were merged upstream
  # but the Ubuntu diff still carries them). Remove such files first so the
  # diff can recreate them cleanly instead of appending duplicate content.
  local _difffile="../${_launchpadpkg}_${_kernelver}-${_ubuntupkg}.diff"
  echo "Removing files that the Ubuntu diff will recreate..."
  # dpkg-source diffs use .orig/ prefix (not /dev/null) for new files.
  # Detect them by @@ -0,0 hunks and grab the +++ path above each.
  grep -B2 '^@@ -0,0 ' "$_difffile" \
    | grep '^+++ ' \
    | sed 's|^+++ [^/]*/||; s/[[:space:]].*//' \
    | sort -u \
    | while read -r f; do
        if [[ -n "$f" && -f "$f" ]]; then
          echo "  removing pre-existing: $f"
          rm -f "$f"
        fi
      done || true

  echo "Applying Ubuntu NVIDIA kernel patches..."
  if ! patch -Np1 --forward < "$_difffile"; then
    error "Failed to apply the Ubuntu NVIDIA kernel patches"
    exit 1
  fi

  # Apply any DGX Spark specific patches from this repo
  local patchdir="${startdir}/patches"
  if [[ -d "$patchdir" ]]; then
    for p in "$patchdir"/*.patch; do
      [[ -f "$p" ]] || continue
      echo "Applying patch: $p"
      patch -Np1 < "$p"
    done
  fi

  # Install the config generated from NVIDIA's annotations.
  cp "$_config" .config
  source "${startdir}/scripts/config-overrides.sh"
  apply_arch_config

  # Set the local version string
  echo "-dgx-spark${_pagesuffix}" > localversion.10-pkgname

  make olddefconfig

  # Verify critical settings survived olddefconfig.
  local _required=(
    DRM_SIMPLEDRM ISO9660_FS SQUASHFS_XZ
    MT7925E MTK_PCIE_HOTPLUG R8127
    ACPI_CPPC_CPUFREQ PINCTRL_MT8901 NVIDIA_FFA_EC
  )
  [[ "$_pagesize" == "64k" ]] && _required+=(ARM64_64K_PAGES)
  for opt in "${_required[@]}"; do
    if ! grep -q "CONFIG_${opt}=[ym]" .config; then
      error "CONFIG_${opt} was stripped by olddefconfig!"
      exit 1
    fi
  done
  if grep -q '^CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT=y' .config; then
    error "KEXEC_HANDOVER_ENABLE_DEFAULT must stay disabled"
    exit 1
  fi

  diff -u "$_config" .config || :

  # Write version file for packaging (used by $(<version) in package functions)
  make -s kernelrelease > version
  echo "Prepared kernel version: $(<version)"
}

build() {
  cd "${srcdir}/${_srcname}"

  # Build kernel image + modules only — skip DTBs (DGX Spark uses ACPI, not device trees)
  # Use image_name to get the correct target (Image.gz when gzip compression is configured)
  make -j"$(nproc)" "$(basename "$(make -s image_name)")" modules
}

_package() {
  pkgdesc="The ${pkgdesc} kernel and modules"
  depends=('coreutils' 'kmod' 'initramfs')
  optdepends=(
    'wireless-regdb: to set the correct wireless channels of your country'
    'linux-firmware: firmware images needed for some devices'
  )
  provides=("linux=${pkgver}")

  cd "${srcdir}/${_srcname}"

  local kernver="$(<version)"
  local modulesdir="${pkgdir}/usr/lib/modules/${kernver}"

  echo "Installing boot image..."
  # Install uncompressed Image — Limine on aarch64 doesn't support gzip-compressed kernels.
  # image_name returns Image.gz but we need the raw Image with ARM64 magic header.
  install -Dm644 "arch/arm64/boot/Image" "${modulesdir}/vmlinuz"
  echo "${pkgbase}" | install -Dm644 /dev/stdin "${modulesdir}/pkgbase"

  echo "Installing modules..."
  make INSTALL_MOD_PATH="${pkgdir}/usr" INSTALL_MOD_STRIP=1 \
    DEPMOD=/doesnt/exist modules_install

  # Remove build and source symlinks - headers package will handle them
  rm -f "${modulesdir}/"{build,source}
}

_package-headers() {
  pkgdesc="Headers and scripts for building modules for the ${pkgdesc} kernel"
  depends=(
    "${pkgbase}=${pkgver}-${pkgrel}"
    'libelf'
    'pahole'
    'zlib'
    'zstd'
  )
  provides=("linux-headers=${pkgver}")

  cd "${srcdir}/${_srcname}"

  local builddir="${pkgdir}/usr/lib/modules/$(<version)/build"

  echo "Installing build files..."
  install -Dt "${builddir}" -m644 .config Makefile Module.symvers \
    System.map localversion.10-pkgname vmlinux
  install -Dt "${builddir}/kernel" -m644 kernel/Makefile
  install -Dt "${builddir}/arch/arm64" -m644 arch/arm64/Makefile
  cp -t "${builddir}" -a scripts

  echo "Installing headers..."
  cp -t "${builddir}" -a include
  cp -t "${builddir}/arch/arm64" -a arch/arm64/include
  install -Dt "${builddir}/arch/arm64/kernel" -m644 \
    arch/arm64/kernel/asm-offsets.s

  if [[ -f tools/bpf/resolve_btfids/resolve_btfids ]]; then
    install -Dt "${builddir}/tools/bpf/resolve_btfids" -m755 \
      tools/bpf/resolve_btfids/resolve_btfids
  fi

  install -Dt "${builddir}/drivers/md" -m644 drivers/md/*.h
  install -Dt "${builddir}/net/mac80211" -m644 net/mac80211/*.h
  install -Dt "${builddir}/drivers/media/i2c" -m644 \
    drivers/media/i2c/msp3400-driver.h
  install -Dt "${builddir}/drivers/media/usb/dvb-usb" -m644 \
    drivers/media/usb/dvb-usb/*.h
  install -Dt "${builddir}/drivers/media/dvb-frontends" -m644 \
    drivers/media/dvb-frontends/*.h
  install -Dt "${builddir}/drivers/media/tuners" -m644 \
    drivers/media/tuners/*.h
  install -Dt "${builddir}/drivers/iio" -m644 drivers/iio/*.h

  echo "Installing KConfig files..."
  find . -name 'Kconfig*' -exec install -Dm644 {} "${builddir}/{}" \;

  echo "Removing unneeded architectures..."
  local arch
  for arch in "${builddir}"/arch/*/; do
    [[ "${arch}" = */arm64/ ]] && continue
    echo "Removing $(basename "${arch}")"
    rm -r "${arch}"
  done

  echo "Removing broken symlinks..."
  find -L "${builddir}" -type l -printf 'Removing %P\n' -delete

  echo "Removing loose objects..."
  find "${builddir}" -type f -name '*.o' -printf 'Removing %P\n' -delete

  echo "Stripping build tools..."
  while read -rd '' file; do
    case "$(file -Sib "$file")" in
      application/x-sharedlib\;*)
        strip -v "${STRIP_SHARED}" "$file" ;;
      application/x-archive\;*)
        strip -v "${STRIP_STATIC}" "$file" ;;
      application/x-executable\;*)
        strip -v "${STRIP_BINARIES}" "$file" ;;
      application/x-pie-executable\;*)
        strip -v "${STRIP_SHARED}" "$file" ;;
    esac
  done < <(find "${builddir}" -type f -perm -u+x ! -name vmlinux -print0)

  echo "Stripping vmlinux..."
  strip -v "${STRIP_STATIC}" "${builddir}/vmlinux"

  echo "Adding symlink..."
  mkdir -p "${pkgdir}/usr/src"
  ln -sr "${builddir}" "${pkgdir}/usr/src/${pkgbase}"
}

for _p in "${pkgname[@]}"; do
  eval "package_${_p}() {
    $(declare -f "_package${_p#${pkgbase}}")
    _package${_p#${pkgbase}}
  }"
done
