#!/usr/bin/env bash
# Arch/DGX Spark overrides applied on top of NVIDIA's annotated config.
# Run from the kernel source tree so scripts/config is available.

apply_arch_config() {
  local config=scripts/config

  # Built-in framebuffer console for the DGX Spark display path.
  "$config" --enable DRM
  "$config" --enable DRM_SIMPLEDRM
  "$config" --enable SYSFB_SIMPLEFB
  "$config" --enable FRAMEBUFFER_CONSOLE_DEFERRED_TAKEOVER

  # archiso live boot.
  "$config" --module ISO9660_FS
  "$config" --enable SQUASHFS_XZ
  "$config" --enable SQUASHFS_LZO
  "$config" --enable SQUASHFS_ZSTD
  "$config" --module DM_SNAPSHOT
  "$config" --module USB_UAS

  # DGX Spark hardware.
  "$config" --module MT7925E
  "$config" --module MTK_PCIE_HOTPLUG
  "$config" --module R8127

  # Keep kexec handover opt-in: its scratch area breaks long-term RDMA pins.
  "$config" --disable KEXEC_HANDOVER_ENABLE_DEFAULT

  # Build with the toolchain available in the Arch build container.
  "$config" --disable RUST
  "$config" --disable MODULE_SIG_ALL
  "$config" --disable MODULE_SIG
  "$config" --set-str SYSTEM_TRUSTED_KEYS ""
  "$config" --set-str SYSTEM_REVOCATION_KEYS ""
}
