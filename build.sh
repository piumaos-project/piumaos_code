#!/usr/bin/env bash
set -euo pipefail

OS_NAME="PiumaOS"
OS_ID="piumaos"
ISO_NAME="piumaos-1.0-amd64.iso"
DISTRO="bookworm"
ARCH="amd64"

WORK_DIR="$(pwd)/work"
CHROOT_DIR="$WORK_DIR/chroot"
ISO_DIR="$WORK_DIR/iso"

rm -rf "$WORK_DIR"
mkdir -p "$CHROOT_DIR" "$ISO_DIR/live" "$ISO_DIR/boot/grub"

# 1. Bootstrap minimo Debian
debootstrap --arch="$ARCH" --variant=minbase "$DISTRO" "$CHROOT_DIR" http://deb.debian.org/debian/

# 2. Montaggi per chroot
mount --bind /dev "$CHROOT_DIR/dev"
mount --bind /dev/pts "$CHROOT_DIR/dev/pts"
mount -t proc proc "$CHROOT_DIR/proc"
mount -t sysfs sys "$CHROOT_DIR/sys"

cleanup() {
  umount -lf "$CHROOT_DIR/dev/pts" 2>/dev/null || true
  umount -lf "$CHROOT_DIR/dev" 2>/dev/null || true
  umount -lf "$CHROOT_DIR/proc" 2>/dev/null || true
  umount -lf "$CHROOT_DIR/sys" 2>/dev/null || true
}
trap cleanup EXIT

# 3. Installazione pacchetti e configurazione base
cat << EOF > "$CHROOT_DIR/setup.sh"
#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y --no-install-recommends \
  linux-image-amd64 \
  live-boot \
  systemd-sysv \
  udev \
  dbus \
  dbus-x11 \
  kmod \
  procps \
  network-manager \
  locales \
  console-setup \
  keyboard-configuration \
  xserver-xorg-core \
  xserver-xorg-legacy \
  xserver-xorg-input-all \
  xserver-xorg-video-fbdev \
  xserver-xorg-video-vesa \
  xserver-xorg-video-vmware \
  xserver-xorg-video-qxl \
  x11-xserver-utils \
  xinit \
  openbox \
  tint2 \
  pcmanfm \
  feh \
  lxterminal \
  arc-theme \
  python3-tk \
  firefox-esr \
  firefox-esr-l10n-it \
  papirus-icon-theme \
  sudo

echo "$OS_ID" > /etc/hostname

cat << 'XWRAP' > /etc/X11/Xwrapper.config
allowed_users=anybody
needs_root_rights=yes
XWRAP

# Lingua e fuso orario italiani
sed -i 's/# it_IT.UTF-8 UTF-8/it_IT.UTF-8 UTF-8/' /etc/locale.gen
locale-gen
update-locale LANG=it_IT.UTF-8
ln -sf /usr/share/zoneinfo/Europe/Rome /etc/localtime

# Tastiera italiana (TTY + Xorg)
cat << 'KBD' > /etc/default/keyboard
XKBMODEL="pc105"
XKBLAYOUT="it"
XKBVARIANT=""
XKBOPTIONS=""
BACKSPACE="guess"
KBD

mkdir -p /etc/X11/xorg.conf.d
cat << 'XKBD' > /etc/X11/xorg.conf.d/00-keyboard.conf
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "it"
EndSection
XKBD

# Utente live con autologin e avvio automatico di X
useradd -m -s /bin/bash -G sudo,video,tty,input user
echo "user:live" | chpasswd
echo "user ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/user

mkdir -p /etc/systemd/system/getty@tty1.service.d
cat << 'AUTOLOGIN' > /etc/systemd/system/getty@tty1.service.d/autologin.conf
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin user --noclear %I \$TERM
AUTOLOGIN

cat << 'XINIT' > /home/user/.xinitrc
exec openbox-session
XINIT

cat << 'PROFILE' >> /home/user/.profile
if [ -z "\$DISPLAY" ] && [ "\$(tty)" = "/dev/tty1" ]; then
  startx -- -keeptty > /home/user/xorg.log 2>&1
fi
PROFILE
EOF

chmod +x "$CHROOT_DIR/setup.sh"
chroot "$CHROOT_DIR" /setup.sh
rm -f "$CHROOT_DIR/setup.sh"

# 4. Copia di overlay/ (etc e home) dentro il sistema
if [ -d "overlay" ]; then
  cp -a overlay/. "$CHROOT_DIR/"
fi

# Sistema permessi e pulizia finale
chroot "$CHROOT_DIR" bash -c "
  chown -R user:user /home/user
  chmod +x /home/user/.config/openbox/autostart 2>/dev/null || true
  chmod +x /usr/local/bin/* 2>/dev/null || true
  apt-get clean
  rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*
  rm -rf /usr/share/doc/* /usr/share/man/* /usr/share/info/*
  find /usr/share/locale -mindepth 1 -maxdepth 1 ! -name 'it*' ! -name 'en*' -exec rm -rf {} +
"

cleanup
trap - EXIT

# 5. Copia kernel e initrd
cp "$CHROOT_DIR"/boot/vmlinuz-* "$ISO_DIR/live/vmlinuz"
cp "$CHROOT_DIR"/boot/initrd.img-* "$ISO_DIR/live/initrd"

# 6. Creazione SquashFS super compresso
mksquashfs "$CHROOT_DIR" "$ISO_DIR/live/filesystem.squashfs" \
  -comp xz -b 1M -Xdict-size 100% -noappend

# 7. Menu GRUB
cat << EOF > "$ISO_DIR/boot/grub/grub.cfg"
set default="0"
set timeout=3
set menu_color_normal=white/black
set menu_color_highlight=black/light-cyan

menuentry "Avvia $OS_NAME (Live)" {
    linux /live/vmlinuz boot=live quiet
    initrd /live/initrd
}

menuentry "Avvia $OS_NAME (Modalita Sicura / Nomodeset)" {
    linux /live/vmlinuz boot=live nomodeset
    initrd /live/initrd
}
EOF

# 8. Generazione ISO
grub-mkrescue -o "$ISO_NAME" "$ISO_DIR"
ls -lh "$ISO_NAME"
