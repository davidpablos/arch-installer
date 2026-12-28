# Guía de Recuperación y Rollback — Arch Linux (`euler`)

Procedimiento paso a paso adaptado exactamente a tu layout actual:
- **EFI (`/boot`):** `/dev/nvme0n1p1` (FAT32, 1 GiB) · Gestor de arranque: **`systemd-boot`**
- **Raíz cifrada:** `/dev/nvme0n1p2` (LUKS2 → `/dev/mapper/cryptroot`) · Sistema de ficheros: **Btrfs**
- **Subvolumen raíz:** `@arch` (`rootflags=subvol=@arch`)
- **Subvolumen de snapshots:** `@arch_snapshots` (`/.snapshots`)
- **Respaldo de `/boot` dentro de cada snapshot:** `/.bootbackup/boot/` *(creado automáticamente por `/etc/pacman.d/hooks/95-bootbackup.hook`)*

> **Nota importante sobre `snapper rollback`:** como `systemd-boot` monta explícitamente `rootflags=subvol=@arch`, **no uses `snapper rollback`** (que solo cambia el subvolumen por defecto de Btrfs y sería ignorado por `rootflags=subvol=@arch`). El método correcto, atómico y 100% fiable para tu configuración es el intercambio de subvolumen descrito en el **Escenario 2**.

---

## Escenario 1 — Entras arrancando con `Arch Linux (LTS)` (sin necesitar USB)

En el menú de **`systemd-boot`** (5 segundos) elige **`Arch Linux (LTS)`** e inicia sesión normal. Una vez dentro, tienes **3 opciones** según lo que se haya roto:

### Opción 1A — Solo falló el kernel `linux` (Wi-Fi, suspensión, vídeo, etc.)
- **Seguir usando `linux-lts` sin tocar nada** hasta que salga la siguiente actualización de `linux` (puedes poner `default arch-lts.conf` en `/boot/loader/loader.conf` si quieres que arranque ahí por defecto mientras tanto).
- **O bajar solo el kernel `linux` a la versión anterior** (recuerda que `paccache` conserva las 3 últimas versiones en caché):
  ```bash
  ls -lt /var/cache/pacman/pkg/linux-[0-9]*
  sudo pacman -U /var/cache/pacman/pkg/linux-<version-anterior>.pkg.tar.zst \
                 /var/cache/pacman/pkg/linux-headers-<version-anterior>.pkg.tar.zst
  ```

### Opción 1B — Falló un paquete concreto (`mesa`, `cosmic`, `networkmanager`, etc.)
Mira qué se actualizó en la última sesión y haz *downgrade* puntual desde tu caché:
```bash
tail -n 60 /var/log/pacman.log
sudo pacman -U /var/cache/pacman/pkg/<paquete-anterior>.pkg.tar.zst
```

### Opción 1C — Rollback completo de `@arch` + `/boot` EN CALIENTE (sin USB)
Si quieres deshacer toda la actualización de golpe, en Btrfs puedes intercambiar `@arch` **desde dentro de `linux-lts` sin usar Live USB** (Btrfs mantiene vivo el subvolumen en uso aunque lo renombres):

```bash
# 1. Ver el número N del snapshot 'pre' bueno
sudo snapper -c root list | tail -n 15

# 2. Montar la raíz Btrfs (subvolid=5)
sudo mount -o subvolid=5 /dev/mapper/cryptroot /mnt

# 3. Apartar el @arch roto y restaurar el snapshot N como nuevo @arch
sudo mv /mnt/@arch /mnt/@arch_broken
sudo btrfs subvolume snapshot /mnt/@arch_snapshots/N/snapshot /mnt/@arch

# 4. Restaurar /boot desde el respaldo de ese snapshot
sudo rsync -a --delete /mnt/@arch/.bootbackup/boot/ /boot/

# 5. Desmontar y reiniciar en el sistema restaurado
sudo umount /mnt
sudo reboot
```
*(Tras reiniciar y comprobar que todo arranca bien, borra `@arch_broken` igual que en el Paso 7 del Escenario 2).*

---

## Escenario 2 — Rollback completo de `@arch` + restauración de `/boot` (desde Arch Live ISO)

Úsalo si el sistema no arranca o quieres volver el sistema entero exactamente al estado previo a una actualización de `pacman`.

> **Tus datos personales no se tocan:** `@arch_home` (`/home`), `@arch_libvirt` (tus VMs), `@arch_docker`, `@arch_log`, `@arch_cache` y `@arch_snapshots` son subvolúmenes independientes y permanecen intactos.

### Paso 1 — Arrancar la Arch Live ISO
Arranca desde un USB de Arch Linux y, si quieres teclado español:
```bash
loadkeys es
```

### Paso 2 — Abrir LUKS2 y montar la raíz superior de Btrfs (`subvolid=5`)
```bash
cryptsetup open /dev/nvme0n1p2 cryptroot
mount -o subvolid=5 /dev/mapper/cryptroot /mnt
```

### Paso 3 — Elegir el snapshot bueno (el `pre` anterior a la actualización rota)
```bash
# Lista los últimos snapshots con su fecha y descripción
grep -H "<date>\|<description>" /mnt/@arch_snapshots/*/info.xml | tail -n 24
```
Identifica el número **`N`** del snapshot bueno (por ejemplo `180`, normalmente un snapshot `pre` de `pacman -Syu`).

### Paso 4 — Intercambio atómico de `@arch` (sin borrar aún el roto)
```bash
# 1. Aparta el @arch roto como respaldo temporal
mv /mnt/@arch /mnt/@arch_broken

# 2. Crea un nuevo subvolumen @arch escribible (sin -r) a partir del snapshot N
btrfs subvolume snapshot /mnt/@arch_snapshots/N/snapshot /mnt/@arch
```
*(Sustituye `N` por el número real del snapshot).*

### Paso 5 — Restaurar `/boot` desde `/.bootbackup/boot/` del snapshot restaurado
Este paso sincroniza el kernel e `initramfs` de `/boot` (FAT32) con los módulos de `/usr/lib/modules` del snapshot `N`:

```bash
mkdir -p /mnt_boot
mount /dev/nvme0n1p1 /mnt_boot

# Verifica que el respaldo está presente (debe listar vmlinuz-linux, initramfs-linux.img, EFI/, loader/)
ls -la /mnt/@arch/.bootbackup/boot/

# Restaura /boot (IMPORTANTE: respeta la barra final "/" en ambas rutas)
rsync -a --delete /mnt/@arch/.bootbackup/boot/ /mnt_boot/
```

> **¿Y si el snapshot `N` fuera tan antiguo que no tuviera `/.bootbackup/boot/`?**  
> Entonces no ejecutes `rsync`; en su lugar, salta al **Escenario 3** para regenerar `initramfs` (o reinstalar la versión exacta del kernel desde `/var/cache/pacman/pkg/`).

### Paso 6 — Desmontar, cerrar LUKS y reiniciar
```bash
umount /mnt_boot
umount /mnt
cryptsetup close cryptroot
reboot
```
Retira el USB. Tu sistema arrancará exactamente en el estado del snapshot `N` con kernel y módulos 100% sincronizados.

### Paso 7 — Borrar `@arch_broken` cuando confirmes que todo va bien
Una vez dentro de tu sistema restaurado y comprobado que todo funciona con normalidad:
```bash
sudo mount -o subvolid=5 /dev/mapper/cryptroot /mnt
sudo btrfs subvolume delete /mnt/@arch_broken
sudo umount /mnt
```

---

## Escenario 3 — Solo se dañó `initramfs` o `systemd-boot` (sin rollback)

Si el sistema está sano pero falló `mkinitcpio` o se borró la entrada UEFI del firmware:

```bash
# Desde Arch Live ISO:
cryptsetup open /dev/nvme0n1p2 cryptroot
mount -o noatime,compress=zstd:3,ssd,space_cache=v2,subvol=@arch /dev/mapper/cryptroot /mnt
mount -o fmask=0077,dmask=0077 /dev/nvme0n1p1 /mnt/boot

arch-chroot /mnt
mkinitcpio -P
bootctl install   # o 'bootctl update' si la entrada UEFI ya existe
exit

umount -R /mnt
cryptsetup close cryptroot
reboot
```

---

## Comprobación rápida recomendada (de vez en cuando)

Para estar tranquilo de que el paracaídas está siempre sano:
```bash
# 1. Confirmar que /.bootbackup/boot/ tiene los kernels actualizados
sudo ls -lh /.bootbackup/boot/

# 2. Ver los últimos snapshots registrados por Snapper / snap-pac
sudo snapper -c root list | tail -n 10
```
