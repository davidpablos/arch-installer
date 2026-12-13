#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Fase 1 (Live ISO): Particionado, LUKS2, Btrfs, pacstrap y fstab
# Uso:
#   chmod +x pre-root.sh post-root.sh
#   ./pre-root.sh [/dev/nvme0n1]
# ==============================================================================

DISK="${1:-/dev/nvme0n1}"
EFI_SIZE="1G"
CRYPT_NAME="cryptroot"
BTRFS_LABEL="ROOT_SYSTEM"
BTRFS_OPTS="noatime,compress=zstd:3,ssd,space_cache=v2,commit=120"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log() {
  printf '\n\033[1;34m==> %s\033[0m\n' "$1"
}

die() {
  printf '\033[1;31mERROR: %s\033[0m\n' "$1" >&2
  exit 1
}

# ------------------------------------------------------------------------------
# 0. Comprobaciones previas
# ------------------------------------------------------------------------------
[[ $EUID -eq 0 ]] || die "Ejecuta este script como root desde la Arch Live ISO."
[[ -d /sys/firmware/efi/efivars ]] || die "El sistema no arrancó en modo UEFI."
[[ -b "$DISK" ]] || die "El disco especificado no existe: $DISK"
[[ -f "${SCRIPT_DIR}/post-root.sh" ]] || die "Falta post-root.sh en ${SCRIPT_DIR}"
[[ -d "${SCRIPT_DIR}/configs" ]] || die "Falta el directorio configs/ en ${SCRIPT_DIR}"

if [[ "$DISK" =~ (nvme|mmcblk|loop) ]]; then
  EFI_PART="${DISK}p1"
  ROOT_PART="${DISK}p2"
else
  EFI_PART="${DISK}1"
  ROOT_PART="${DISK}2"
fi

echo "Disco seleccionado para BORRAR COMPLETAMENTE: $DISK"
lsblk -o NAME,SIZE,MODEL,TYPE,FSTYPE "$DISK"
echo ""
read -r -p "¿Seguro que quieres destruir todos los datos de $DISK? Escribe SI para continuar: " CONFIRM
[[ "$CONFIRM" == "SI" ]] || die "Operación cancelada por el usuario."

# ------------------------------------------------------------------------------
# 1. Reloj del sistema y particionado GPT
# ------------------------------------------------------------------------------
log "1/7 Sincronizando reloj NTP y creando tabla GPT en $DISK"
timedatectl set-ntp true

wipefs -a "$DISK"
sgdisk --zap-all "$DISK"
sgdisk -n "1:0:+${EFI_SIZE}" -t 1:ef00 -c 1:EFI "$DISK"
sgdisk -n "2:0:0"            -t 2:8309 -c 2:CRYPTROOT "$DISK"
partprobe "$DISK"
udevadm settle

# ------------------------------------------------------------------------------
# 2. Formato EFI y cifrado LUKS2
# ------------------------------------------------------------------------------
log "2/7 Formateando EFI ($EFI_PART) y cifrando raíz con LUKS2 ($ROOT_PART)"
mkfs.vfat -F 32 -n EFI "$EFI_PART"

cryptsetup luksFormat --type luks2 "$ROOT_PART"
cryptsetup open --allow-discards "$ROOT_PART" "$CRYPT_NAME"

# ------------------------------------------------------------------------------
# 3. Sistema de ficheros Btrfs y subvolúmenes
# ------------------------------------------------------------------------------
log "3/7 Creando Btrfs y subvolúmenes"
mkfs.btrfs -f -L "$BTRFS_LABEL" "/dev/mapper/${CRYPT_NAME}"

mount "/dev/mapper/${CRYPT_NAME}" /mnt
for subvol in \
  @arch \
  @arch_home \
  @arch_cache \
  @arch_log \
  @build \
  @arch_libvirt \
  @arch_docker \
  @arch_snapshots; do
  btrfs subvolume create "/mnt/${subvol}"
done
umount /mnt

# ------------------------------------------------------------------------------
# 4. Montaje de subvolúmenes, nodatacow (+C) y /boot con máscara 0077
# ------------------------------------------------------------------------------
log "4/7 Montando subvolúmenes y aplicando nodatacow en docker/libvirt"
mount -o "${BTRFS_OPTS},subvol=@arch" "/dev/mapper/${CRYPT_NAME}" /mnt

mkdir -p /mnt/{boot,home,var/cache,var/log,var/lib/libvirt,var/lib/docker,var/tmp,.snapshots}

mount -o "${BTRFS_OPTS},subvol=@arch_home"      "/dev/mapper/${CRYPT_NAME}" /mnt/home
mount -o "${BTRFS_OPTS},subvol=@arch_cache"     "/dev/mapper/${CRYPT_NAME}" /mnt/var/cache
mount -o "${BTRFS_OPTS},subvol=@arch_log"       "/dev/mapper/${CRYPT_NAME}" /mnt/var/log
mount -o "${BTRFS_OPTS},subvol=@build"          "/dev/mapper/${CRYPT_NAME}" /mnt/var/tmp
mount -o "${BTRFS_OPTS},subvol=@arch_libvirt"   "/dev/mapper/${CRYPT_NAME}" /mnt/var/lib/libvirt
mount -o "${BTRFS_OPTS},subvol=@arch_docker"    "/dev/mapper/${CRYPT_NAME}" /mnt/var/lib/docker
mount -o "${BTRFS_OPTS},subvol=@arch_snapshots" "/dev/mapper/${CRYPT_NAME}" /mnt/.snapshots

# nodatacow (+C) debe aplicarse con los directorios vacíos
chattr +C /mnt/var/lib/docker
chattr +C /mnt/var/lib/libvirt

# Permisos 0077 para proteger random-seed de systemd-boot (se hereda en genfstab)
mount -o fmask=0077,dmask=0077 "$EFI_PART" /mnt/boot

# ------------------------------------------------------------------------------
# 5. Mirrors rápidos (ES/FR/DE) y llaves de Pacman
# ------------------------------------------------------------------------------
log "5/7 Actualizando mirrors con Reflector y archlinux-keyring"
reflector \
  --country Spain,France,Germany \
  --protocol https \
  --latest 10 \
  --sort rate \
  --age 24 \
  --save /etc/pacman.d/mirrorlist

pacman -Sy --needed --noconfirm archlinux-keyring

# ------------------------------------------------------------------------------
# 6. Instalación del sistema base (pacstrap) y fstab
# ------------------------------------------------------------------------------
log "6/7 Instalando sistema base (linux + linux-lts) con pacstrap"
pacstrap -K /mnt \
  base \
  base-devel \
  linux \
  linux-headers \
  linux-lts \
  linux-lts-headers \
  linux-firmware \
  intel-ucode \
  btrfs-progs \
  efibootmgr \
  mkinitcpio \
  networkmanager \
  sudo \
  neovim \
  git \
  rsync \
  zsh

genfstab -U /mnt >> /mnt/etc/fstab

# ------------------------------------------------------------------------------
# 7. Copiar scripts y configuraciones dentro del nuevo sistema
# ------------------------------------------------------------------------------
log "7/7 Copiando post-root.sh y configs/ en /mnt/root/myarch"
mkdir -p /mnt/root/myarch
cp -a "${SCRIPT_DIR}/post-root.sh" /mnt/root/myarch/
cp -a "${SCRIPT_DIR}/configs"      /mnt/root/myarch/
chmod +x /mnt/root/myarch/post-root.sh

cat > /mnt/root/myarch/.install-env <<EOF
DISK="${DISK}"
EFI_PART="${EFI_PART}"
ROOT_PART="${ROOT_PART}"
CRYPT_NAME="${CRYPT_NAME}"
EOF

echo ""
echo "=============================================================================="
echo " Fase 1 completada. Ahora entrarás en arch-chroot /mnt."
echo " Dentro del chroot, ejecuta:"
echo "     /root/myarch/post-root.sh"
echo "=============================================================================="
echo ""
arch-chroot /mnt
