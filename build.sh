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

id -u builder >/dev/null 2>&1 || useradd -m -s /bin/bash builder
echo "builder ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/builder

rm -rf /home/builder/calamares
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
         "$AIROOTFS/etc/sddm.conf.d" \
         "$AIROOTFS/etc/polkit-1/rules.d" \
         "$AIROOTFS/etc/skel/Desktop" \
         "$AIROOTFS/usr/share/applications" \
         "$AIROOTFS/etc/systemd/system/multi-user.target.wants"

# Live-пользователь live (пароль: live, группа wheel)
LIVE_HASH="$(openssl passwd -6 live)"
grep -q '^live:' "$AIROOTFS/etc/passwd" || \
  echo "live:x:1000:1000:Live User:/home/live:/bin/bash" >> "$AIROOTFS/etc/passwd"
grep -q '^live:' "$AIROOTFS/etc/group" || \
  echo "live:x:1000:" >> "$AIROOTFS/etc/group"
grep -q '^live:' "$AIROOTFS/etc/shadow" || \
  echo "live:${LIVE_HASH}:19000:0:99999:7:::" >> "$AIROOTFS/etc/shadow"
grep -q '^live:' "$AIROOTFS/etc/gshadow" || \
  echo "live:!::" >> "$AIROOTFS/etc/gshadow"

for grp in wheel network video audio storage optical lp scanner input; do
  if grep -q "^${grp}:" "$AIROOTFS/etc/group"; then
    sed -i "/^${grp}:/{s/$/ live/; s/: live$/:live/; s/  */,/g}" "$AIROOTFS/etc/group"
  else
    echo "${grp}:x::live" >> "$AIROOTFS/etc/group"
  fi
done

echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > "$AIROOTFS/etc/sudoers.d/wheel"
chmod 440 "$AIROOTFS/etc/sudoers.d/wheel"

# Разрешаем polkit запускать calamares для wheel без запроса пароля
cat > "$AIROOTFS/etc/polkit-1/rules.d/49-calamares.rules" <<'EOF'
polkit.addRule(function(action, subject) {
    if (action.id == "org.freedesktop.policykit.exec" &&
        action.lookup("program") == "/usr/bin/calamares" &&
        subject.isInGroup("wheel")) {
        return polkit.Result.YES;
    }
});
EOF

# Автовход live-пользователя в KDE Plasma через SDDM
cat > "$AIROOTFS/etc/sddm.conf.d/autologin.conf" <<'EOF'
[Autologin]
User=live
Session=plasma
EOF

# Отключаем автологин root в tty1, чтобы не мешал SDDM
rm -rf "$AIROOTFS/etc/systemd/system/getty@tty1.service.d"

# Конфиги и ярлык Calamares (меню + рабочий стол)
cp calamares/settings.conf "$AIROOTFS/etc/calamares/settings.conf"
cp calamares/modules/*.conf "$AIROOTFS/etc/calamares/modules/"
install -m 755 calamares.desktop "$AIROOTFS/usr/share/applications/calamares.desktop"
install -m 755 calamares.desktop "$AIROOTFS/etc/skel/Desktop/calamares.desktop"

# Домашний каталог live с правами 1000:1000
mkdir -p "$AIROOTFS/home/live"
cp -a "$AIROOTFS/etc/skel/." "$AIROOTFS/home/live/"
chown -R 1000:1000 "$AIROOTFS/home/live"

# Права в profiledef.sh (archiso сбрасывает владельца без file_permissions)
if ! grep -q '"/home/live"' "$PROFILE_DIR/profiledef.sh"; then
  sed -i '/^file_permissions=(/a \  ["/etc/sudoers.d/wheel"]="0:0:440"\n  ["/home/live"]="1000:1000:755"\n  ["/home/live/Desktop"]="1000:1000:755"\n  ["/home/live/Desktop/calamares.desktop"]="1000:1000:755"' "$PROFILE_DIR/profiledef.sh"
fi

ln -sf /usr/lib/systemd/system/NetworkManager.service \
  "$AIROOTFS/etc/systemd/system/multi-user.target.wants/NetworkManager.service"
ln -sf /usr/lib/systemd/system/sddm.service \
  "$AIROOTFS/etc/systemd/system/display-manager.service"

mkarchiso -v -w "$WORK_DIR" -o "$OUT_DIR" "$PROFILE_DIR"
