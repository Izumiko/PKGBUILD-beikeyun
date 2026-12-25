# PKGBUILD-beikeyun

## PKGBUILD scripts for Arch Linux ARM on Beikeyun P1

- **Linux & Firmware**: Prebuilt `rockchip64` kernel (`edge` by default, or `current` via `_branch=current`) and firmware fetched from Armbian.
- **U-Boot**: Self-compiled mainline U-Boot (`v2026.10`) from <https://github.com/Izumiko/uboot-beikeyun>.
- **DTB**: Extracted from flippy's `dtb-rockchip-6.18.71-flippy-95+.tar.gz` (https://www.right.com.cn/forum/thread-4076037-1-1.html).

### Build packages

0. Install prerequisites:
```shell
# pacman -S base-devel
```

1. Build all packages with `./build.sh` (or build a single package as a non-root user):
```shell
# ./build.sh
```
Or manually per package:
```shell
$ cd <package directory>
$ makepkg -Cf
```
To build the `current` kernel branch instead of `edge`:
```shell
$ cd linux-aarch64-beikeyun-p1
$ _branch=current makepkg -Cf
```

2. Install built packages:
```shell
# pacman -U <package name>.pkg.tar.zst
```

### Build disk image

Supports both `aarch64` and `x86_64` hosts (`parted`, `losetup`, `mkfs.ext4`, `bsdtar`, `zstd`, plus `qemu-aarch64-static` + `binfmt_misc` on non-aarch64 hosts):

```shell
# ./build-image/build-arch.sh release <ArchLinuxARM-aarch64-latest.tar.gz> <linuxpkg> <firmwarepkg> <ubootpkg>
```

Output `.img.zst` is written to `build-image/output/`. You can override image size in MiB via `ROOTSIZE` (default `2048`).
