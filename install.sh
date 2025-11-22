#!/usr/bin/env bash
# install-arch-macair-2015.sh
# Script de instalação semi-automático do Arch Linux para MacBook Air 11" A1465 (2015)
# ATENÇÃO: este script APAGA O DISCO. Faça backup antes.
# Uso: baixe a ISO do Arch, rode o live environment, conecte internet via tether/cabo,
# copie este script para /root e execute: sudo bash install-arch-macair-2015.sh

set -euo pipefail
IFS=$'\n\t'

# ===== CONFIGURAÇÃO (edite antes de rodar) =====
DEVICE="/dev/sda"       # disco alvo (troque para /dev/sda se necessário)
EFI_SIZE="+300M"            # tamanho da partição EFI
USERNAME="genesio"      # nome de usuário a ser criado
HOSTNAME="macair"           # hostname
ROOT_FS_TYPE="ext4"         # ext4 ou btrfs
TIMEZONE="America/Sao_Paulo"
LOCALES=("en_US.UTF-8" "pt_BR.UTF-8")
KEYMAP="br-abnt2"
INSTALL_GUI="yes"           # yes -> instala pacotes base para Wayland/Hyprland (ver notas)
DESKTOP="hyprland"         # hyprland (Wayland)
# ===============================================

confirm(){
  echo
  echo "===== RESUMO ====="
  echo "DISCO:  $DEVICE"
  echo "USUÁRIO: $USERNAME"
  echo "HOSTNAME: $HOSTNAME"
  echo "ROOT FS: $ROOT_FS_TYPE"
  echo "GUI: $INSTALL_GUI"
  echo
  read -rp "Continuar e apagar todo o disco ${DEVICE}? [type 'YES' to continue] ": a
  if [[ "$a" != "YES" ]]; then
    echo "Abortando."
    exit 1
  fi
}

require_root(){
  if [[ $(id -u) -ne 0 ]]; then
    echo "Execute este script como root (sudo)."
    exit 1
  fi
}

partition_disk(){
  echo "Particionando $DEVICE..."
  # Wipe GPT and existing data
  sgdisk --zap-all "$DEVICE"
  sgdisk -o "$DEVICE"            # create new GPT

  # Partition 1: EFI
  sgdisk -n 1:0:${EFI_SIZE} -t 1:ef00 "$DEVICE"
  # Partition 2: Linux root (rest)
  sgdisk -n 2:0:0 -t 2:8300 "$DEVICE"

  # Inform the kernel
  partprobe "$DEVICE"
  sleep 1
}

format_and_mount(){
  echo "Formatando e montando..."
  EFI_PART="${DEVICE}p1"
  ROOT_PART="${DEVICE}p2"
  # handle /dev/nvme0n1p1 vs /dev/sda1
  if [[ ! -b "$EFI_PART" ]]; then
    EFI_PART="${DEVICE}1"
    ROOT_PART="${DEVICE}2"
  fi

  mkfs.fat -F32 "$EFI_PART"
  if [[ "$ROOT_FS_TYPE" == "btrfs" ]]; then
    mkfs.btrfs -f "$ROOT_PART"
  else
    mkfs.ext4 -F "$ROOT_PART"
  fi

  mount "$ROOT_PART" /mnt
  mkdir -p /mnt/efi
  mount "$EFI_PART" /mnt/efi
}

install_base(){
  echo "Instalando base e kernel LTS... Isso pode demorar."
  pacstrap /mnt base linux-lts linux-lts-headers linux-firmware vim sudo networkmanager
  pacstrap /mnt base-devel
}

generate_fstab(){
  echo "Gerando /etc/fstab..."
  genfstab -U /mnt >> /mnt/etc/fstab
}

configure_system(){
  echo "Configurando o sistema dentro do chroot..."
  arch-chroot /mnt /bin/bash -e <<EOF
set -e
# Hostname
echo "$HOSTNAME" > /etc/hostname

# Hosts
cat > /etc/hosts <<H
127.0.0.1   localhost
::1         localhost
127.0.1.1   $HOSTNAME
H

# Locale
cat > /etc/locale.gen <<LOCALES
$(printf "%s\n" "${LOCALES[@]}")
LOCALES
locale-gen
echo "LANG=pt_BR.UTF-8" > /etc/locale.conf

# Timezone
ln -sf /usr/share/zoneinfo/$TIMEZONE /etc/localtime
hwclock --systohc

# Keymap
echo "KEYMAP=$KEYMAP" > /etc/vconsole.conf

# Root password
echo "Defina a senha do root (no prompt):"
passwd root

# Create user
useradd -m -G wheel -s /bin/bash "$USERNAME"
echo "Defina a senha para $USERNAME (no prompt):"
passwd "$USERNAME"

# sudoers
sed -i 's/# %wheel ALL=(ALL) ALL/%wheel ALL=(ALL) ALL/' /etc/sudoers

# bootloader: systemd-boot (recomendado para Mac EFI)
bootctl install || true
BOOT_UUID=$(blkid -s UUID -o value ${ROOT_PART})
mkdir -p /boot/loader/entries
cat > /boot/loader/entries/arch.conf <<BL
title   Arch Linux (LTS)
linux   /vmlinuz-linux-lts
initrd  /initramfs-linux-lts.img
options root=UUID=$BOOT_UUID rw
BL
cat > /boot/loader/loader.conf <<LOA
default arch
timeout 3
console-mode keep
editor  no
LOA

# Enable network
systemctl enable NetworkManager

# Broadcom Wi-Fi attempt
# Try to install broadcom driver from official repos first
if pacman -Ss broadcom-wl | grep -q "community"; then
  pacman -S --noconfirm broadcom-wl
  modprobe wl || true
else
  echo "\nAVISO: pacote 'broadcom-wl' não encontrado nos repositórios padrão.\nVocê pode instalar o driver via AUR (broadcom-wl-dkms) depois.\n"
fi

# Install Wayland/Hyprland stack (optional)
if [[ "$INSTALL_GUI" == "yes" ]]; then
  pacman -S --noconfirm xorg-server xorg-apps xorg-xinit
  pacman -S --noconfirm wayland wayland-protocols wlroots
  # Hyprland/Hyprland-related packages (nomes comuns; podem variar)
  pacman -S --noconfirm hyprland swaybg wofi waybar mako foot xdg-desktop-portal-wlr
  # Pipewire for audio
  pacman -S --noconfirm pipewire pipewire-pulse wireplumber
  systemctl enable --now pipewire
fi

# Essentials
pacman -S --noconfirm git

exit
EOF
}

final_steps(){
  echo "Instalação concluída. Desmontando e reiniciando..."
  umount -R /mnt
  echo "Reinicie a máquina. Segure Option (⌥) na inicialização e escolha 'EFI Boot' -> Arch Linux." 
}

# ===== Script execution =====
require_root
confirm
partition_disk
format_and_mount
install_base
generate_fstab
configure_system
final_steps

# ==========================
# Notas finais (não parte do script):
# - Este script tenta instalar o driver Broadcom via pacman; se o pacote não existir, você terá que
#   instalar "broadcom-wl-dkms" via AUR (ou compilar manualmente) dentro do sistema instalado.
# - Os nomes dos pacotes Hyprland/Wayland podem variar ao longo do tempo; se pacman falhar para
#   algum pacote Hyprland, instale-os manualmente após o primeiro boot usando pacman/AUR.
# - Verifique DEVICE e USERNAME no topo antes de rodar. O script APAGA O DISCO especificado.
# - Se seu SSD não aparecer no Live ISO, use uma ISO Arch com kernel compatível (ex.: versões de 2024.06–2024.09)
# ==========================
