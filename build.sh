#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_USER="${BUILD_USER:-alarm}"

run_as_builder() {
	if [[ "${EUID}" -eq 0 ]]; then
		runuser -u "${BUILD_USER}" -- "$@"
	else
		"$@"
	fi
}

build_pkg() {
	local pkg_dir="$1"
	local label="$2"

	echo "Building ${label}..."
	(
		cd "${ROOT}/${pkg_dir}"
		run_as_builder makepkg -Ccf

		shopt -s nullglob
		local pkgs=(*.pkg.tar.*)
		shopt -u nullglob
		if [[ ${#pkgs[@]} -eq 0 ]]; then
			echo "No package output produced in ${pkg_dir}" >&2
			exit 1
		fi
		mv "${pkgs[@]}" "${ROOT}/"
	)
	printf 'done.\n\n'
}

if [[ "${EUID}" -eq 0 ]]; then
	chown -R "${BUILD_USER}:${BUILD_USER}" \
		"${ROOT}/linux-aarch64-beikeyun-p1" \
		"${ROOT}/linux-firmware-armbian" \
		"${ROOT}/linux-uboot-beikeyun-p1"
fi

build_pkg "linux-aarch64-beikeyun-p1" "Linux image"
build_pkg "linux-firmware-armbian" "Linux Firmware"
build_pkg "linux-uboot-beikeyun-p1" "U-Boot"
