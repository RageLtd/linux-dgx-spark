# linux-dgx-spark

Arch Linux kernel package for the NVIDIA DGX Spark (GB10 Grace-Blackwell).

## Acknowledgements

This project builds on the work of others:

- **[graham33/nixos-dgx-spark](https://github.com/graham33/nixos-dgx-spark)** — did the hard work of reverse-engineering NVIDIA's kernel config requirements from their Debian package annotations and validating them on real hardware. Their work inspired this project and shaped the Arch overlays; the build now consumes NVIDIA's annotations directly.
- **[NVIDIA / Canonical](https://launchpad.net/ubuntu/+source/linux-nvidia-7.3)** — the kernel source itself comes from NVIDIA's Ubuntu kernel fork published on Launchpad, which includes patches for ConnectX-7 networking and Grace-Blackwell SoC support not yet in mainline Linux.
- **[linux-cachyos](https://github.com/CachyOS/linux-cachyos)** — PKGBUILD structure and packaging patterns used as a reference for the Arch kernel package layout.

---

Builds NVIDIA's custom kernel with the DGX Spark config. The source package
is pinned in `configs/version.env` and fetched from Launchpad; both 4K and
64K configs are generated from NVIDIA's Debian annotations.

## Why this exists

The DGX Spark ships with NVIDIA's Ubuntu fork (DGX OS). The stock Ubuntu kernel
is required for working Ethernet (ConnectX-7) and full GPU support — a standard
kernel lacks the necessary patches. This package brings that kernel to Arch Linux.

## Status

> **Early / experimental.** Boot testing welcome.

## Building

### Prerequisites

- Docker with `linux/arm64` support (Apple Silicon runs this natively)
- Or Arch Linux ARM running natively on aarch64

### Docker build (recommended)

Choose one command. Each selected kernel comes with its matching headers.

```bash
./build.sh            # 4K only (default)
./build.sh -p 64k     # 64K only
./build.sh -p both    # 4K, then 64K
```

With `-p both`, the script fetches the sources once, builds one Docker image,
and generates both configs in a single pass. It runs `makepkg` once per
variant. Use `./build.sh -f -p both` to overwrite existing packages.

You can also run individual steps.

```bash
./build.sh download     # fetch pinned sources into cache/ without Docker
./build.sh config       # download and generate both configs
./build.sh pkg          # package 4K using the existing config
./build.sh -p both pkg  # package both using the existing configs
```

### 64K page-size variant

`linux-dgx-spark-64k` is the same kernel with 64K pages, mirroring the
`kernel-64k` variant Red Hat ships for the GB10. NVIDIA recommends 64K pages
for Grace-class unified memory throughput, at the cost of higher memory
overhead and possible breakage in userspace that assumes 4K pages (some
Electron builds, `box64`, older jemalloc). Both variants install side by side
(separate pkgbase, modules, and initramfs) so you can A/B them from the
bootloader menu. The 4K and 64K builds keep separate incremental build trees
in the Docker volume.

To force a clean build, delete the Docker volume:

```bash
docker volume rm dgx-spark-builddir
```

### Native aarch64 build (no Docker)

Run these commands from the repository root as a regular user. The download
step and config generator only need to run once for both variants.

```bash
sudo pacman -S --needed base-devel python bc pahole
./build.sh download
bash scripts/gen-config.sh
```

Each `makepkg` invocation builds one variant. Run either line or both in
sequence. These commands reuse the source cache and keep separate build
trees under `.build/`. Omitting `_PAGESIZE` selects 4K.

```bash
SRCDEST="$PWD/cache" BUILDDIR="$PWD/.build" _PAGESIZE=4k makepkg -s
SRCDEST="$PWD/cache" BUILDDIR="$PWD/.build" _PAGESIZE=64k makepkg -s
```

### Output

| Page size | Kernel and modules | Headers |
| --- | --- | --- |
| 4K | `linux-dgx-spark` | `linux-dgx-spark-headers` |
| 64K | `linux-dgx-spark-64k` | `linux-dgx-spark-64k-headers` |

### Install on the Spark

```bash
sudo pacman -U linux-dgx-spark-*.pkg.tar.xz
sudo grub-mkconfig -o /boot/grub/grub.cfg
reboot
```

pacman's `initramfs` hook runs `mkinitcpio` automatically.

## How it works

```
Launchpad linux-nvidia-7.3 (pinned)
                  ↓
        NVIDIA Debian diff
                  ↓
     NVIDIA Debian annotations
                                            ↓
                        Arch/DGX Spark config overrides
                                              ↓
                                    make olddefconfig
                                              ↓
                                    configs/config.aarch64 + config.aarch64-64k
                                            ↓
                                        PKGBUILD
```

The 4K and 64K configs both come from NVIDIA's own annotations. A small local
overlay adds archiso boot support, DGX Spark hardware options, and Arch build
settings. `scripts/gen-config.sh` uses the kernel's `scripts/config` tool and
`olddefconfig` to produce the final files.

## Contributing

PRs welcome, especially:
- Keeping up with new kernel versions from NVIDIA
- Testing on the Asus Ascent GX10 (same GB10 silicon)

## GPU driver

No companion driver package is needed: Arch Linux ARM ships `nvidia-open-dkms`
and `nvidia-utils` for aarch64 (610.57.04+, which supports the GB10). Install
them alongside `linux-dgx-spark-headers` and DKMS builds the open kernel
modules (nvidia, nvidia-uvm, nvidia-drm, nvidia-modeset, nvidia-peermem) for
every installed kernel variant automatically.

## License

PKGBUILD and scripts: MIT
Linux kernel: GPL-2.0
