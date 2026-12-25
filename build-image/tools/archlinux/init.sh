#!/bin/bash
set -euo pipefail

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# remove stock kernel and firmware packages
mapfile -t stock_pkgs < <(pacman -Qq | grep -E '^(linux-aarch64|linux-firmware($|-))' || true)
if [[ ${#stock_pkgs[@]} -gt 0 ]]; then
	pacman -Rdd --noconfirm "${stock_pkgs[@]}"
fi

# set /etc/fstab
if ! grep -q '/dev/mmcblk0p1' /etc/fstab; then
	echo "/dev/mmcblk0p1 / ext4 defaults,noatime,errors=remount-ro,discard 0 1" >> /etc/fstab
fi

# set ntp server
sed -i '/^#NTP=/cNTP=time1.aliyun.com 2001:470:0:50::2' /etc/systemd/timesyncd.conf

# set sshd_config to allow root login
sed -i '/^#PermitRootLogin/cPermitRootLogin yes' /etc/ssh/sshd_config

# set hostname
echo 'beikeyun' > /etc/hostname

# set locale
echo 'en_US.UTF-8 UTF-8' > /etc/locale.gen
locale-gen
echo 'LANG=en_US.UTF-8' > /etc/locale.conf
echo 'KEYMAP=us' > /etc/vconsole.conf
ln -sf ../usr/share/zoneinfo/Asia/Shanghai /etc/localtime

# change mirrors
echo 'Server = https://mirrors.tuna.tsinghua.edu.cn/archlinuxarm/$arch/$repo' > /etc/pacman.d/mirrorlist

echo "root:admin" | chpasswd

mkdir -p /boot /usr/lib/modules /usr/lib/firmware
touch /boot/.skip_flash_uboot

shopt -s nullglob
pkgs=()
for pkg in /root/pkgs/*.pkg.tar.*; do
	[[ "${pkg}" == *.sig ]] && continue
	pkgs+=("${pkg}")
done
if [[ ${#pkgs[@]} -eq 0 ]]; then
	echo "No packages found in /root/pkgs" >&2
	exit 1
fi
pacman -U --noconfirm "${pkgs[@]}"

rm -f /boot/.skip_flash_uboot
rm -rf /root/pkgs

# clean
pacman -Sc --noconfirm
rm -rf /var/log/journal
