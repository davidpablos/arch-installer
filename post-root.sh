#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Fase 2 (arch-chroot): Configuración integral de Arch Linux
# Uso dentro de arch-chroot /mnt:
#   /root/myarch/post-root.sh
# ==============================================================================

# --- Parámetros personalizables -----------------------------------------------
HOSTNAME="euler"
USERNAME="dpablos"
USER_SHELL="/usr/bin/zsh"
TIMEZONE="Europe/Madrid"

# Módulos opcionales (true / false)
ENABLE_INTEL_TWEAKS=true      # i915 FBC/PSR, pcie_aspm=force, thermald, power-profiles-daemon
INSTALL_COSMIC=true           # Escritorio COSMIC + cosmic-greeter + codecs/gvfs
INSTALL_VIRTUALIZATION=true   # Docker + libvirt/QEMU/virt-manager
INSTALL_APPS=true             # Apps habituales (Firefox, Kitty, Starship, VSCode, etc.)
# ------------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${SCRIPT_DIR}/configs"

if [[ -f "${SCRIPT_DIR}/.install-env" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/.install-env"
fi

CRYPT_NAME="${CRYPT_NAME:-cryptroot}"
ROOT_PART="${ROOT_PART:-/dev/nvme0n1p2}"

log() {
  printf '\n\033[1;34m==> %s\033[0m\n' "$1"
}

die() {
  printf '\033[1;31mERROR: %s\033[0m\n' "$1" >&2
  exit 1
}

[[ $EUID -eq 0 ]] || die "Ejecuta este script como root dentro de arch-chroot."
[[ -d "$CONFIG_DIR" ]] || die "No se encontró el directorio configs/ en ${SCRIPT_DIR}"

# ------------------------------------------------------------------------------
# 1. Zona horaria, locales y hostname
# ------------------------------------------------------------------------------
log "1/11 Configurando zona horaria, locales, teclado y hostname"
ln -sf "/usr/share/zoneinfo/${TIMEZONE}" /etc/localtime
hwclock --systohc

sed -i 's/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
sed -i 's/^#es_ES.UTF-8 UTF-8/es_ES.UTF-8 UTF-8/' /etc/locale.gen
locale-gen

install -Dm644 "${CONFIG_DIR}/etc/locale.conf"   /etc/locale.conf
install -Dm644 "${CONFIG_DIR}/etc/vconsole.conf" /etc/vconsole.conf

echo "$HOSTNAME" > /etc/hostname
cat > /etc/hosts <<EOF
127.0.0.1        localhost
::1              localhost
127.0.1.1        ${HOSTNAME}.localdomain   ${HOSTNAME}
EOF

# ------------------------------------------------------------------------------
# 2. Pacman, makepkg y Reflector
# ------------------------------------------------------------------------------
log "2/11 Configurando pacman.conf, makepkg (sin -debug) y reflector"
sed -i 's/^#Color/Color/' /etc/pacman.conf
grep -q '^ILoveCandy' /etc/pacman.conf || sed -i '/^Color/a ILoveCandy' /etc/pacman.conf
sed -i 's/^#CheckSpace/CheckSpace/' /etc/pacman.conf
sed -i 's/^#VerbosePkgLists/VerbosePkgLists/' /etc/pacman.conf
sed -i 's/^#ParallelDownloads = 5/ParallelDownloads = 5/' /etc/pacman.conf
sed -i '/^#\[multilib\]/,/^#Include = \/etc\/pacman.d\/mirrorlist/ s/^#//' /etc/pacman.conf

install -Dm644 "${CONFIG_DIR}/etc/makepkg.conf.d/10-nodebug.conf" /etc/makepkg.conf.d/10-nodebug.conf
install -Dm644 "${CONFIG_DIR}/etc/xdg/reflector/reflector.conf"   /etc/xdg/reflector/reflector.conf

# ------------------------------------------------------------------------------
# 3. Instalación de paquetes del sistema y stacks seleccionados
# ------------------------------------------------------------------------------
log "3/11 Instalando paquetes del sistema"
PKGS=(
  # Red, mirrors, mantenimiento y utilidades base
  wpa_supplicant
  bluez
  bluez-utils
  reflector
  pacman-contrib
  snapper
  snap-pac
  zram-generator
  firewalld
  udiskie
  inotify-tools
  man-db
  man-pages
  7zip
  unzip
  zip
  unrar
  wget
  usbutils
  lsof
  jq
  stow
  bind
  whois
  sshfs
  # Gráficos Intel / Mesa
  mesa
  lib32-mesa
  vulkan-intel
  intel-media-driver
)

if [[ "$ENABLE_INTEL_TWEAKS" == true ]]; then
  PKGS+=(
    thermald
    power-profiles-daemon
    powertop
    brightnessctl
  )
fi

if [[ "$INSTALL_COSMIC" == true ]]; then
  PKGS+=(
    cosmic
    xdg-user-dirs
    network-manager-applet
    wl-clipboard
    gvfs-mtp
    gvfs-gphoto2
    libmtp
    gnome-themes-extra
    gst-libav
    gst-plugins-bad
    gst-plugins-ugly
  )
fi

if [[ "$INSTALL_VIRTUALIZATION" == true ]]; then
  PKGS+=(
    docker
    docker-buildx
    docker-compose
    libvirt
    qemu-desktop
    virt-manager
    virt-viewer
    virtiofsd
    edk2-ovmf
    dnsmasq
  )
fi

if [[ "$INSTALL_APPS" == true ]]; then
  PKGS+=(
    firefox
    kitty
    tmux
    starship
    btop
    tldr
    nano
    yazi
    zoxide
    ttf-jetbrains-mono-nerd
    ttf-nerd-fonts-symbols
    fzf
    ripgrep
    fd
    bat
    glow
    eza
    tree
    ncdu
    fastfetch
    uv
    bash-language-server
    obsidian
    vlc
    papers
    loupe
    foliate
    qalculate-gtk
    transmission-gtk
    kdeconnect
    code
    intellij-idea-oss
    torbrowser-launcher
  )
fi

SNAP_PAC_SKIP=y pacman -Syu --needed --noconfirm "${PKGS[@]}"

# ------------------------------------------------------------------------------
# 4. Instalación de ficheros de configuración desde configs/
# ------------------------------------------------------------------------------
log "4/11 Instalando ficheros de configuración (ZRAM, journald, hooks, snap-pac, i915)"
install -Dm644 "${CONFIG_DIR}/etc/systemd/zram-generator.conf"               /etc/systemd/zram-generator.conf
install -Dm644 "${CONFIG_DIR}/etc/systemd/journald.conf.d/00-journal-size.conf" /etc/systemd/journald.conf.d/00-journal-size.conf
install -Dm644 "${CONFIG_DIR}/etc/pacman.d/hooks/95-bootbackup.hook"         /etc/pacman.d/hooks/95-bootbackup.hook
install -Dm644 "${CONFIG_DIR}/etc/snap-pac.ini"                              /etc/snap-pac.ini

if [[ "$ENABLE_INTEL_TWEAKS" == true ]]; then
  install -Dm644 "${CONFIG_DIR}/etc/modprobe.d/i915.conf" /etc/modprobe.d/i915.conf
fi

# ------------------------------------------------------------------------------
# 5. mkinitcpio (hooks modernos systemd + sd-encrypt + btrfs)
# ------------------------------------------------------------------------------
log "5/11 Configurando mkinitcpio y regenerando initramfs"
sed -i 's/^HOOKS=.*/HOOKS=(base systemd autodetect modconf kms keyboard sd-vconsole block sd-encrypt btrfs filesystems)/' /etc/mkinitcpio.conf
mkinitcpio -P

# ------------------------------------------------------------------------------
# 6. systemd-boot (linux + linux-lts + TRIM en LUKS)
# ------------------------------------------------------------------------------
log "6/11 Instalando y configurando systemd-boot (Arch + Arch LTS)"
bootctl install
install -Dm644 "${CONFIG_DIR}/boot/loader/loader.conf" /boot/loader/loader.conf

UUID="$(blkid -s UUID -o value "$ROOT_PART")"
[[ -n "$UUID" ]] || die "No se pudo obtener el UUID de $ROOT_PART"

KERNEL_OPTS="rd.luks.name=${UUID}=${CRYPT_NAME} root=/dev/mapper/${CRYPT_NAME} rootflags=subvol=@arch rw rd.luks.options=discard"
if [[ "$ENABLE_INTEL_TWEAKS" == true ]]; then
  KERNEL_OPTS="${KERNEL_OPTS} pcie_aspm=force"
fi

cat > /boot/loader/entries/arch.conf <<EOF
title   Arch Linux
linux   /vmlinuz-linux
initrd  /intel-ucode.img
initrd  /initramfs-linux.img
options ${KERNEL_OPTS}
EOF

cat > /boot/loader/entries/arch-lts.conf <<EOF
title   Arch Linux (LTS)
linux   /vmlinuz-linux-lts
initrd  /intel-ucode.img
initrd  /initramfs-linux-lts.img
options ${KERNEL_OPTS}
EOF

# Respaldo inicial de /boot dentro de @arch
rsync -a --delete /boot /.bootbackup

# ------------------------------------------------------------------------------
# 7. Snapper en chroot (--no-dbus) usando el subvolumen @arch_snapshots
#    Truco Btrfs: snapper create-config exige crear un subvolumen anidado
#    /.snapshots; lo borramos y montamos nuestro @arch_snapshots de /etc/fstab.
# ------------------------------------------------------------------------------
log "7/11 Configurando Snapper para root (@arch_snapshots)"
if [[ ! -f /etc/snapper/configs/root ]]; then
  if mountpoint -q /.snapshots; then
    umount /.snapshots
  fi
  rm -rf /.snapshots
  snapper --no-dbus -c root create-config /
  btrfs subvolume delete /.snapshots
  mkdir -p /.snapshots
  mount /.snapshots
  chown :wheel /.snapshots
  chmod 750 /.snapshots
fi

snapper --no-dbus -c root set-config \
  ALLOW_GROUPS="wheel" \
  SYNC_ACL="yes" \
  NUMBER_LIMIT="25" \
  NUMBER_LIMIT_IMPORTANT="10" \
  TIMELINE_LIMIT_HOURLY="5" \
  TIMELINE_LIMIT_DAILY="7" \
  TIMELINE_LIMIT_WEEKLY="0" \
  TIMELINE_LIMIT_MONTHLY="0" \
  TIMELINE_LIMIT_YEARLY="0"

# ------------------------------------------------------------------------------
# 8. Usuario, grupos y sudoers (drop-in validado con visudo)
# ------------------------------------------------------------------------------
log "8/11 Configurando contraseñas, usuario $USERNAME y sudoers"
echo "Define la contraseña de root:"
passwd

USER_GROUPS="wheel"
if [[ "$INSTALL_VIRTUALIZATION" == true ]]; then
  USER_GROUPS="${USER_GROUPS},kvm,docker,libvirt"
fi

if ! id "$USERNAME" &>/dev/null; then
  useradd -m -G "$USER_GROUPS" -s "$USER_SHELL" "$USERNAME"
else
  usermod -aG "$USER_GROUPS" -s "$USER_SHELL" "$USERNAME"
fi

echo "Define la contraseña de ${USERNAME}:"
passwd "$USERNAME"

install -Dm440 "${CONFIG_DIR}/etc/sudoers.d/10-wheel" /etc/sudoers.d/10-wheel
visudo -cf /etc/sudoers.d/10-wheel

# ------------------------------------------------------------------------------
# 9. Habilitación de servicios y timers
# ------------------------------------------------------------------------------
log "9/11 Habilitando servicios y timers de mantenimiento"
SERVICES=(
  NetworkManager.service
  bluetooth.service
  systemd-timesyncd.service
  systemd-boot-update.service
  systemd-oomd.service
  firewalld.service
  reflector.timer
  fstrim.timer
  btrfs-scrub@-.timer
  paccache.timer
  snapper-timeline.timer
  snapper-cleanup.timer
)

if [[ "$ENABLE_INTEL_TWEAKS" == true ]]; then
  SERVICES+=(
    thermald.service
    power-profiles-daemon.service
  )
fi

if [[ "$INSTALL_COSMIC" == true ]]; then
  SERVICES+=(cosmic-greeter.service)
fi

if [[ "$INSTALL_VIRTUALIZATION" == true ]]; then
  SERVICES+=(
    docker.socket
    libvirtd.socket
  )
fi

systemctl enable "${SERVICES[@]}"

# ------------------------------------------------------------------------------
# 10. Limpieza temporal de .install-env
# ------------------------------------------------------------------------------
log "10/11 Verificación rápida dentro del chroot"
ls -la /boot/loader/entries/
grep '/boot' /etc/fstab

# ------------------------------------------------------------------------------
# 11. Instrucciones finales
# ------------------------------------------------------------------------------
log "11/11 Instalación completada"
cat <<'EOF'
==============================================================================
 ¡Sistema configurado! Siguientes pasos:
   1. Sal del chroot:   exit
   2. Desmonta todo:    umount -R /mnt
   3. Reinicia:         reboot

 Tras el primer arranque como usuario normal:
   1. Restaurar dotfiles con GNU Stow:
        git clone https://github.com/davidpablos/dotfiles.git ~/dotfiles
        cd ~/dotfiles && stow zsh starship kitty tmux yazi btop cosmic nvim vscode

   2. (Opcional) Instalar paru y paquetes AUR:
        git clone https://aur.archlinux.org/paru.git /tmp/paru
        cd /tmp/paru && makepkg -si
        paru -S antigravity rmlint cupola-git untrunc-git
==============================================================================
EOF
