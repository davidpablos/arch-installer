# arch-installer — Instalación reproducible de Arch Linux

Scripts y configuraciones para desplegar Arch Linux en portátil Intel con **LUKS2 + Btrfs + Snapper/`snap-pac` + `systemd-boot` + ZRAM + `firewalld` + COSMIC**.

## Estructura

- `pre-root.sh` — **Fase 1 (Live ISO):** particionado GPT (1 GiB EFI + LUKS2), subvolúmenes Btrfs (`@arch`, `@arch_home`, `@arch_cache`, `@arch_log`, `@build`, `@arch_libvirt`, `@arch_docker`, `@arch_snapshots`), `chattr +C` en Docker/libvirt, `/boot` con `fmask=0077,dmask=0077`, Reflector (ES/FR/DE), `pacstrap` (`linux` + `linux-lts`), `genfstab` y copia de `post-root.sh` + `configs/` a `/mnt/root/myarch/`.
- `post-root.sh` — **Fase 2 (`arch-chroot`):** locales/zona horaria, `pacman.conf` (`multilib`, `ParallelDownloads`, `ILoveCandy`), `makepkg` sin `-debug`, `mkinitcpio` (`systemd` + `sd-encrypt` + `btrfs`), `systemd-boot` (`arch.conf` + `arch-lts.conf` + `rd.luks.options=discard` + `pcie_aspm=force`), hook `95-bootbackup.hook`, Snapper (`--no-dbus` con `@arch_snapshots`), `snap-pac`, ZRAM (`zstd`), `systemd-oomd`, `firewalld`, `bluetooth`, `thermald`, timers (`fstrim`, `btrfs-scrub`, `paccache`, `reflector`, `snapper`), COSMIC, Docker y libvirt/QEMU (`virtiofsd` incluido).
- `configs/` — Ficheros de configuración base que `post-root.sh` despliega en `/etc` y `/boot/loader`.
- [`RECOVERY.md`](RECOVERY.md) — Guía paso a paso de recuperación y rollback con Snapper + `/.bootbackup` (tanto desde `linux-lts` como desde una Live ISO).

## Uso desde la Arch Live ISO

```bash
# 1. Conectar a red (cable o iwctl) y clonar el repositorio
git clone https://github.com/davidpablos/arch-installer.git
cd arch-installer
chmod +x pre-root.sh post-root.sh

# 2. Fase 1: particionado, cifrado, Btrfs y pacstrap (pide confirmación "SI")
./pre-root.sh /dev/nvme0n1

# 3. Ya dentro de arch-chroot /mnt, ejecutar Fase 2:
/root/myarch/post-root.sh

# 4. Salir y reiniciar
exit
umount -R /mnt
reboot
```

## Personalización

Al principio de `post-root.sh` puedes activar o desactivar módulos con `true`/`false`:

```bash
ENABLE_INTEL_TWEAKS=true      # i915 FBC/PSR, pcie_aspm=force, thermald, power-profiles-daemon
INSTALL_COSMIC=true           # Escritorio COSMIC + cosmic-greeter + codecs/gvfs
INSTALL_VIRTUALIZATION=true   # Docker + libvirt/QEMU/virt-manager/virtiofsd
INSTALL_APPS=true             # Apps habituales (Firefox, Kitty, Starship, Neovim deps, VSCode, etc.)
```

## Post-arranque

### 1. Restaurar dotfiles con GNU Stow

```bash
git clone https://github.com/davidpablos/dotfiles.git ~/dotfiles
cd ~/dotfiles
stow zsh starship kitty tmux yazi btop cosmic nvim vscode
```

### 2. Paquetes AUR (opcional)

`makepkg` no debe ejecutarse como `root` dentro del chroot. Tras el primer inicio de sesión como tu usuario:

```bash
git clone https://aur.archlinux.org/paru.git /tmp/paru
cd /tmp/paru && makepkg -si
paru -S antigravity rmlint cupola-git untrunc-git
```

## Recuperación ante fallos

Consulta [`RECOVERY.md`](RECOVERY.md) para restaurar el sistema mediante el kernel `Arch Linux (LTS)`, los snapshots de Snapper y el respaldo automático de `/boot` (`/.bootbackup/boot/`).
