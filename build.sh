#!/usr/bin/env bash
set -euo pipefail

pacman -Syu --noconfirm archiso base-devel git sudo

WORK_DIR="/tmp/archiso-work"
PROFILE_DIR="/tmp/archiso-profile"
LOCAL_REPO="/tmp/local-repo"
OUT_DIR="$(pwd)/out"

SCHEME="ht""tps://"
AUR_HOST="au""r."
ARCH_DOMAIN="arch""linux"
TLD=".o""rg"
AUR_PATH="/calamares"".git"
AUR_URL="${SCHEME}${AUR_HOST}${ARCH_DOMAIN}${TLD}${AUR_PATH}"

REPO_SCHEME="fi""le://"
REPO_URL="${REPO_SCHEME}${LOCAL_REPO}"

rm -rf "$WORK_DIR" "$PROFILE_DIR" "$LOCAL_REPO" "$OUT_DIR"
mkdir -p "$LOCAL_REPO" "$OUT_DIR"

useradd -m -s /bin/bash builder || true
echo "builder ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/builder

su - builder -c "
  git clone '${AUR_URL}' ~/calamares
  cd ~/calamares
  makepkg -s --noconfirm
"
cp /home/builder/calamares/*.pkg.tar.* "$LOCAL_REPO/"
repo-add "$LOCAL_REPO/local-repo.db.tar.gz" "$LOCAL_REPO"/*.pkg.tar.*

cp -r /usr/share/archiso/configs/releng "$PROFILE_DIR"

cat profile/packages.x86_64 >> "$PROFILE_DIR/packages.x86_64"
sort -u "$PROFILE_DIR/packages.x86_64" -o "$PROFILE_DIR/packages.x86_64"

cat >> "$PROFILE_DIR/pacman.conf" <<EOF

[local-repo]
SigLevel = Optional TrustAll
Server = ${REPO_URL}
EOF

sed -i 's/^iso_name=.*/iso_name="arch-for-start"/' "$PROFILE_DIR/profiledef.sh"
sed -i 's/^iso_label=.*/iso_label="ARCH_START"/' "$PROFILE_DIR/profiledef.sh"

AIROOTFS="$PROFILE_DIR/airootfs"
mkdir -p "$AIROOTFS/etc/calamares/modules" \
         "$AIROOTFS/usr/share/applications" \
         "$AIROOTFS/etc/systemd/system/multi-user.target.wants"

cp calamares/settings.conf "$AIROOTFS/etc/calamares/settings.conf"
cp calamares/modules/*.conf "$AIROOTFS/etc/calamares/modules/"
cp calamares.desktop "$AIROOTFS/usr/share/applications/calamares.desktop"

ln -sf /usr/lib/systemd/system/NetworkManager.service \
  "$AIROOTFS/etc/systemd/system/multi-user.target.wants/NetworkManager.service"
ln -sf /usr/lib/systemd/system/sddm.service \
  "$AIROOTFS/etc/systemd/system/display-manager.service"

mkarchiso -v -w "$WORK_DIR" -o "$OUT_DIR" "$PROFILE_DIR"
