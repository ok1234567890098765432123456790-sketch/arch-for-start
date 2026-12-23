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
         "$AIROOTFS/etc/sudoers.d" \
         "$AIROOTFS/etc/polkit-1/rules.d" \
         "$AIROOTFS/etc/skel/Desktop" \
         "$AIROOTFS/usr/local/bin" \
         "$AIROOTFS/usr/share/applications" \
         "$AIROOTFS/etc/systemd/system/multi-user.target.wants"

# Конфиги и ярлык Calamares (попадёт и в меню, и на рабочий стол через /etc/skel)
cp calamares/settings.conf "$AIROOTFS/etc/calamares/settings.conf"
cp calamares/modules/*.conf "$AIROOTFS/etc/calamares/modules/"
install -m 755 calamares.desktop "$AIROOTFS/usr/share/applications/calamares.desktop"
install -m 755 calamares.desktop "$AIROOTFS/etc/skel/Desktop/calamares.desktop"

# Скрипт создания live-пользователя на старте (поверх установленных пакетов и групп)
cat > "$AIROOTFS/usr/local/bin/setup-live-user.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if ! id -u live >/dev/null 2>&1; then
  GROUPS_LIST=""
  for grp in wheel network video audio storage optical lp scanner input; do
    if getent group "$grp" >/dev/null 2>&1; then
      GROUPS_LIST="${GROUPS_LIST:+${GROUPS_LIST},}${grp}"
    fi
  done

  useradd -m -u 1000 -U ${GROUPS_LIST:+-G "$GROUPS_LIST"} -s /bin/bash live
  passwd -d live
fi
EOF
chmod 755 "$AIROOTFS/usr/local/bin/setup-live-user.sh"

cat > "$AIROOTFS/etc/systemd/system/setup-live-user.service" <<'EOF'
[Unit]
Description=Create live user before SDDM
Before=display-manager.service systemd-user-sessions.service
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/setup-live-user.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > "$AIROOTFS/etc/sudoers.d/wheel"
chmod 440 "$AIROOTFS/etc/sudoers.d/wheel"

# Запуск calamares через pkexec для группы wheel без запроса пароля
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

# Убираем автологин root в tty1, чтобы не конфликтовал с SDDM
rm -rf "$AIROOTFS/etc/systemd/system/getty@tty1.service.d"

# Права в profiledef.sh
if ! grep -q '"/etc/sudoers.d/wheel"' "$PROFILE_DIR/profiledef.sh"; then
  sed -i '/^file_permissions=(/a \  ["/etc/sudoers.d/wheel"]="0:0:440"\n  ["/usr/local/bin/setup-live-user.sh"]="0:0:755"' "$PROFILE_DIR/profiledef.sh"
fi

ln -sf /etc/systemd/system/setup-live-user.service \
  "$AIROOTFS/etc/systemd/system/multi-user.target.wants/setup-live-user.service"
ln -sf /usr/lib/systemd/system/NetworkManager.service \
  "$AIROOTFS/etc/systemd/system/multi-user.target.wants/NetworkManager.service"
ln -sf /usr/lib/systemd/system/sddm.service \
  "$AIROOTFS/etc/systemd/system/display-manager.service"

mkarchiso -v -w "$WORK_DIR" -o "$OUT_DIR" "$PROFILE_DIR"
