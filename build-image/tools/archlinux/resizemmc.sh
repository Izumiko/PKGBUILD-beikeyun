#!/bin/bash
set -euo pipefail

if [[ -e /.need_resize ]]; then
	sfdisk --relocate gpt-bak-std --no-reread --force /dev/mmcblk0
	echo ", +" | sfdisk -N 1 --no-reread --force /dev/mmcblk0
	partx -u /dev/mmcblk0
	resize2fs /dev/mmcblk0p1
	/usr/bin/pacman-key --init
	/usr/bin/pacman-key --populate archlinuxarm
	rm -f /.need_resize
	echo "resize and keyring init done"
fi
