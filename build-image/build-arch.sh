#!/bin/bash
# requirements: parted losetup mkfs.ext4 bsdtar zstd (and qemu-aarch64-static + binfmt_misc on non-aarch64 hosts)
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
	echo "Please run as root" >&2
	exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
rootfs_mount_point="${SCRIPT_DIR}/arch_rootfs"
tmpdir="${SCRIPT_DIR}/tmp"
output="${SCRIPT_DIR}/output"
qemu_fallback="${SCRIPT_DIR}/tools/qemu/qemu-aarch64-static.gz"

ORIGIN="latest"
TARGET="beikeyun-$(date +%Y-%m-%d)"
ROOTSIZE="${ROOTSIZE:-2048}"
ROOTOFFSET=32768

loopdev=""
mounted=0
chroot_qemu_copied=""
binfmt_registered=""

cleanup() {
	set +e
	if [[ -n "${chroot_qemu_copied}" && -e "${chroot_qemu_copied}" ]]; then
		rm -f "${chroot_qemu_copied}"
	fi
	if [[ "${mounted}" -eq 1 ]]; then
		umount -R "${rootfs_mount_point}" 2>/dev/null || true
		rmdir "${rootfs_mount_point}" 2>/dev/null || true
	fi
	if [[ -n "${loopdev}" ]]; then
		losetup -d "${loopdev}" 2>/dev/null || true
	fi
	if [[ -n "${binfmt_registered}" && -e "${binfmt_registered}" ]]; then
		echo -1 > "${binfmt_registered}" 2>/dev/null || true
	fi
	rm -rf "${tmpdir}"
}
trap cleanup EXIT

setup_qemu_for_chroot() {
	if [[ ! -e /proc/sys/fs/binfmt_misc/register ]]; then
		modprobe binfmt_misc 2>/dev/null || true
	fi
	if [[ ! -e /proc/sys/fs/binfmt_misc/register ]]; then
		mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null || true
	fi
	if [[ ! -e /proc/sys/fs/binfmt_misc/register ]]; then
		echo "Could not initialize binfmt_misc for qemu!" >&2
		exit 1
	fi

	local entry base flags interp
	for entry in /proc/sys/fs/binfmt_misc/*; do
		[[ -f "${entry}" ]] || continue
		base="$(basename "${entry}")"
		[[ "${base}" == "register" || "${base}" == "status" ]] && continue
		if grep -qx 'enabled' "${entry}" && grep -q '^magic .*7f454c460201010000000000000000000200b700' "${entry}"; then
			flags="$(awk '/^flags:/{print $2}' "${entry}")"
			if [[ "${flags}" == *F* ]]; then
				echo "Using host fix-binary binfmt_misc handler (${base})"
				return 0
			fi
			interp="$(awk '/^interpreter /{print $2; exit}' "${entry}")"
			if [[ -z "${interp}" ]]; then
				continue
			fi
			echo "Using existing binfmt_misc handler (${base} -> ${interp})"
			mkdir -p "${rootfs_mount_point}$(dirname "${interp}")"
			if [[ -x "${interp}" ]]; then
				cp -Lf "${interp}" "${rootfs_mount_point}${interp}"
			elif [[ -f "${qemu_fallback}" ]]; then
				gzip -dc "${qemu_fallback}" > "${rootfs_mount_point}${interp}"
			else
				echo "Interpreter ${interp} not found and fallback ${qemu_fallback} missing. Please install qemu-user-static." >&2
				exit 1
			fi
			chmod 755 "${rootfs_mount_point}${interp}"
			chroot_qemu_copied="${rootfs_mount_point}${interp}"
			return 0
		fi
	done

	local sys_qemu target_qemu
	sys_qemu="$(command -v qemu-aarch64-static || true)"
	if [[ -z "${sys_qemu}" && -x /usr/bin/qemu-aarch64-static ]]; then
		sys_qemu="/usr/bin/qemu-aarch64-static"
	fi
	target_qemu="${rootfs_mount_point}/usr/bin/qemu-aarch64-static"
	mkdir -p "${rootfs_mount_point}/usr/bin"
	if [[ -n "${sys_qemu}" && -x "${sys_qemu}" ]]; then
		echo "Using system qemu binary: ${sys_qemu}"
		cp -Lf "${sys_qemu}" "${target_qemu}"
	elif [[ -f "${qemu_fallback}" ]]; then
		echo "System qemu-aarch64-static not found, falling back to ${qemu_fallback}"
		gzip -dc "${qemu_fallback}" > "${target_qemu}"
	else
		echo "qemu-aarch64-static not found on host and fallback ${qemu_fallback} missing. Please install qemu-user-static." >&2
		exit 1
	fi
	chmod 755 "${target_qemu}"
	chroot_qemu_copied="${target_qemu}"

	if [[ -e /proc/sys/fs/binfmt_misc/beikeyun-arm64 ]]; then
		echo -1 > /proc/sys/fs/binfmt_misc/beikeyun-arm64
	fi
	echo ':beikeyun-arm64:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7\x00:\xff\xff\xff\xff\xff\xff\xff\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/usr/bin/qemu-aarch64-static:OC' > /proc/sys/fs/binfmt_misc/register
	binfmt_registered="/proc/sys/fs/binfmt_misc/beikeyun-arm64"
}

prepare_pkgs() {
	local rootfs="$1"
	local linuxpkg="$2"
	local firmwarepkg="$3"
	local ubootpkg="$4"

	[[ -f "${rootfs}" ]] || { echo "archlinux rootfs file not found: ${rootfs}" >&2; return 1; }
	[[ -f "${linuxpkg}" ]] || { echo "Linux package not found: ${linuxpkg}" >&2; return 1; }
	[[ -f "${firmwarepkg}" ]] || { echo "Firmware package not found: ${firmwarepkg}" >&2; return 1; }
	[[ -f "${ubootpkg}" ]] || { echo "U-Boot package not found: ${ubootpkg}" >&2; return 1; }

	rm -rf "${tmpdir}"
	mkdir -p "${tmpdir}/pkgs"
	cp "${linuxpkg}" "${firmwarepkg}" "${ubootpkg}" "${tmpdir}/pkgs/"
}

func_generate() {
	local rootfs="$1"
	local linuxpkg="$2"
	local firmwarepkg="$3"
	local ubootpkg="$4"
	local img_new="${5:-archlinux.img}"
	if [[ -z "${img_new}" ]]; then
		img_new="archlinux.img"
	fi

	prepare_pkgs "${rootfs}" "${linuxpkg}" "${firmwarepkg}" "${ubootpkg}"

	mkdir -p "${output}"
	rm -f "${output}/${img_new}"

	echo "create rootfs, size: ${ROOTSIZE}M"
	truncate -s "${ROOTSIZE}M" "${output}/${img_new}"
	parted -s "${output}/${img_new}" -- mktable gpt
	parted -s "${output}/${img_new}" -- mkpart rootfs ext4 "${ROOTOFFSET}s" 100%

	loopdev="$(losetup -P -f --show "${output}/${img_new}")"
	partprobe "${loopdev}" 2>/dev/null || true
	udevadm settle 2>/dev/null || true

	local -a mkfs_opts=(-q -m 2)
	if mkfs.ext4 -V 2>&1 | awk '/^mke2fs /{split($2,v,"."); if (v[1]>1 || (v[1]==1 && v[2]>=47)) ok=1} END{exit !ok}'; then
		mkfs_opts+=(-O '^orphan_file,^metadata_csum_seed')
	fi
	mkfs.ext4 "${mkfs_opts[@]}" "${loopdev}p1"

	mkdir -p "${rootfs_mount_point}"
	mount "${loopdev}p1" "${rootfs_mount_point}"
	mounted=1

	echo "extract archlinux rootfs (${rootfs}) to ${rootfs_mount_point}"
	bsdtar --numeric-owner -xpf "${rootfs}" -C "${rootfs_mount_point}" \
		--exclude 'boot/*' --exclude 'usr/lib/modules/*' --exclude 'usr/lib/firmware/*'

	if [[ "$(uname -m)" != "aarch64" ]]; then
		echo "configure binfmt/qemu for chroot"
		setup_qemu_for_chroot
	fi

	cp -r "${tmpdir}/pkgs" "${rootfs_mount_point}/root/"
	install -m 755 "${SCRIPT_DIR}/tools/archlinux/init.sh" "${rootfs_mount_point}/init.sh"

	echo "chroot to archlinux rootfs"
	mount -t proc /proc "${rootfs_mount_point}/proc/"
	mount -o bind /sys "${rootfs_mount_point}/sys/"
	mount -o bind /dev "${rootfs_mount_point}/dev/"
	mkdir -p "${rootfs_mount_point}/dev/pts" "${rootfs_mount_point}/run"
	mount -o bind /dev/pts "${rootfs_mount_point}/dev/pts/"
	mount -t tmpfs tmpfs "${rootfs_mount_point}/run/"
	LANG=C LC_ALL=C chroot "${rootfs_mount_point}" /init.sh

	rm -f "${rootfs_mount_point}/init.sh"
	if [[ -n "${chroot_qemu_copied}" ]]; then
		rm -f "${chroot_qemu_copied}"
		chroot_qemu_copied=""
	fi

	echo "add resize mmc script"
	install -D -m 644 "${SCRIPT_DIR}/tools/archlinux/resizemmc.service" "${rootfs_mount_point}/usr/lib/systemd/system/resizemmc.service"
	install -D -m 755 "${SCRIPT_DIR}/tools/archlinux/resizemmc.sh" "${rootfs_mount_point}/usr/local/sbin/resizemmc.sh"
	mkdir -p "${rootfs_mount_point}/etc/systemd/system/basic.target.wants"
	ln -sf /usr/lib/systemd/system/resizemmc.service "${rootfs_mount_point}/etc/systemd/system/basic.target.wants/resizemmc.service"
	touch "${rootfs_mount_point}/.need_resize"

	cp "${rootfs_mount_point}/boot/idbloader.img" "${tmpdir}/idbloader.img"
	cp "${rootfs_mount_point}/boot/u-boot.itb" "${tmpdir}/u-boot.itb"

	umount -R "${rootfs_mount_point}"
	mounted=0
	rmdir "${rootfs_mount_point}" 2>/dev/null || true
	losetup -d "${loopdev}"
	loopdev=""

	echo "Generating release image"
	if [[ -f "${tmpdir}/idbloader.img" && -f "${tmpdir}/u-boot.itb" ]]; then
		dd if="${tmpdir}/idbloader.img" of="${output}/${img_new}" seek=64 conv=notrunc status=none
		dd if="${tmpdir}/u-boot.itb" of="${output}/${img_new}" seek=16384 conv=notrunc status=none
	else
		echo "Missing idbloader.img or u-boot.itb!" >&2
		exit 1
	fi
	sync
}

func_release() {
	local rootfs="$1"
	local linuxpkg="$2"
	local firmwarepkg="$3"
	local ubootpkg="$4"

	echo "archlinux rootfs: ${rootfs}"
	echo "Linux package file: ${linuxpkg}"
	echo "Firmware package file: ${firmwarepkg}"
	echo "U-Boot package file: ${ubootpkg}"

	local base imgname_new
	base="$(basename "${rootfs}")"
	base="${base%.tar.gz}"
	base="${base%.tar.xz}"
	base="${base%.tgz}"
	if [[ "${base}" == *"${ORIGIN}"* ]]; then
		imgname_new="${base//${ORIGIN}/${TARGET}}.img"
	else
		imgname_new="${base}-${TARGET}.img"
	fi

	func_generate "${rootfs}" "${linuxpkg}" "${firmwarepkg}" "${ubootpkg}" "${imgname_new}"
	zstd -f -T0 --rm -9 "${output}/${imgname_new}"
	echo "new image file: ${imgname_new}.zst"
}

usage() {
	echo "Usage: $0 { generate <rootfs> <linuxpkg> <firmwarepkg> <ubootpkg> [img_new] | release <rootfs> <linuxpkg> <firmwarepkg> <ubootpkg> }" >&2
}

case "${1:-}" in
generate)
	if [[ $# -lt 5 || $# -gt 6 ]]; then
		usage
		exit 1
	fi
	func_generate "$2" "$3" "$4" "$5" "${6:-}"
	;;
release)
	if [[ $# -ne 5 ]]; then
		usage
		exit 1
	fi
	func_release "$2" "$3" "$4" "$5"
	;;
*)
	usage
	exit 1
	;;
esac
