#!/usr/bin/env bash
# Prépare la carte SD (ou une image) de la DE10-Nano ou de la DE10-Standard (BOARD) :
#   p3  2048 → 4095     1 Mo   type a2   U-Boot + SPL (écrit avec dd)
#   p1  4096 → 524287   254 Mo FAT32     zImage, dtb(s), extlinux/extlinux.conf, soc_system.rbf
#   p2  524288 → fin           ext4      rootfs (rootfs.tar.bz2)
#
# Usage : sudo scripts/build-sdcard.sh /dev/sdX     écrit directement sur la carte (EFFACÉE)
#         sudo scripts/build-sdcard.sh               crée l'image emb/sdcard/sdcard.img
# Variables : BOARD (de10-nano, ou de10-standard), IMAGE, IMAGE_SIZE (2G),
#   FPGA : design de fpga/<FPGA>/ (défaut : celui de la carte ; FPGA= vide : aucun),
#   RBF : autre bitstream, copié en soc_system.rbf (prioritaire sur FPGA ; RBF= vide : aucun),
#   DTB : celui que démarre extlinux.conf. Défaut : DTB du design.conf placé à côté du rbf,
#         sinon celui du HPS seul (boards/<BOARD>.conf) ; tous les DTB de la carte sont
#         copiés sur la partition FAT,
#   BOOTARGS, EMB, YES=1 (pas de confirmation)
# Prérequis : scripts/build-uboot.sh, build-kernel.sh et build-rootfs.sh déjà lancés.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMB="${EMB:-$ROOT/emb}"
# Carte : boards/<BOARD>.conf
BOARD="${BOARD:-de10-nano}"
[[ "$BOARD" =~ ^[a-z0-9-]+$ && -f "$ROOT/boards/$BOARD.conf" ]] \
    || { echo "Erreur : BOARD=$BOARD inconnue (cartes : $(cd "$ROOT/boards" && ls -- *.conf | sed 's/\.conf$//' | xargs))" >&2; exit 1; }
# shellcheck source=/dev/null
source "$ROOT/boards/$BOARD.conf"
UBOOT_SFP="$EMB/u-boot-$BOARD.sfp"
KERNEL_DIR="$EMB/linux-socfpga"
ZIMAGE="$KERNEL_DIR/arch/arm/boot/zImage"
DTB_DIR="$KERNEL_DIR/arch/arm/boot/dts/intel/socfpga"
FPGA="${FPGA-$BOARD_FPGA}"       # FPGA= (vide) : pas de bitstream
DEFAULT_RBF="${FPGA:+$ROOT/fpga/$FPGA/soc_system.rbf}"
TARBALL="$EMB/rootfs.tar.bz2"
RBF="${RBF-$DEFAULT_RBF}"        # RBF= (vide) : pas de bitstream
IMAGE="${IMAGE:-$EMB/sdcard/sdcard.img}"
IMAGE_SIZE="${IMAGE_SIZE:-2G}"
BOOTARGS="${BOOTARGS:-root=/dev/mmcblk0p2 rw rootwait earlyprintk console=ttyS0,115200n8}"
YES="${YES:-0}"
WORK=""          # points de montage temporaires
LOOPDEV=""       # périphérique loop en mode image

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mErreur :\033[0m %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 0
fi

if [[ $EUID -ne 0 ]]; then
    exec sudo --preserve-env=BOARD,EMB,DTB,FPGA,RBF,IMAGE,IMAGE_SIZE,BOOTARGS,YES "$0" "$@"
fi

DEVICE="${1:-}"

cleanup() {
    set +e
    if [[ -n "$WORK" ]]; then
        mountpoint -q "$WORK/fat"  && umount "$WORK/fat"
        mountpoint -q "$WORK/ext4" && umount "$WORK/ext4"
        rmdir "$WORK/fat" "$WORK/ext4" "$WORK" 2>/dev/null
    fi
    [[ -n "$LOOPDEV" ]] && losetup -d "$LOOPDEV"
    return 0
}
trap cleanup EXIT

# /dev/sdb → /dev/sdb1 ; /dev/mmcblk0, /dev/loop0, /dev/nvme0n1 → ...p1
part() { [[ "$1" =~ [0-9]$ ]] && echo "${1}p$2" || echo "$1$2"; }

check_inputs() {
    local f
    for f in sfdisk mkfs.vfat mkfs.ext4 losetup partprobe; do
        command -v "$f" >/dev/null || die "$f introuvable (sudo apt install fdisk dosfstools e2fsprogs parted)"
    done
    [[ -f "$UBOOT_SFP" ]] || die "$UBOOT_SFP absent : lancer BOARD=$BOARD scripts/build-uboot.sh"
    (( $(stat -c %s "$UBOOT_SFP") <= 1024 * 1024 )) || die "u-boot-with-spl.sfp dépasse la partition a2 (1 Mo)"
    [[ -f "$ZIMAGE" ]]   || die "$ZIMAGE absent : lancer scripts/build-kernel.sh"
    [[ -f "$TARBALL" ]]  || die "$TARBALL absent : lancer scripts/build-rootfs.sh"
    if [[ -z "$RBF" ]]; then
        info "Pas de bitstream : le FPGA ne sera pas programmé au démarrage"
    else
        [[ -f "$RBF" ]] || die "$RBF absent : l'installer avec scripts/add-rbf.sh. Designs : $(ls "$ROOT/fpga" 2>/dev/null | xargs) (FPGA= vide : pas de bitstream)"
        info "Bitstream : $RBF (copié en soc_system.rbf)"
    fi
    # le DTB doit correspondre au bitstream : les IP du FPGA n'existent que s'il est chargé
    local conf=""
    [[ -z "$RBF" ]] || conf="$(dirname "$RBF")/design.conf"
    if [[ -z "${DTB:-}" && -f "$conf" ]]; then
        DTB="$(sed -n 's/^DTB=//p' "$conf" | tail -1)"
        [[ -n "$DTB" ]] || die "pas de ligne DTB= dans $conf"
    fi
    # un rbf d'une autre carte est refusé par le FPGA
    local design_board=""
    [[ ! -f "$conf" ]] || design_board="$(sed -n 's/^BOARD=//p' "$conf" | tail -1)"
    [[ -z "$design_board" || "$design_board" == "$BOARD" ]] \
        || die "$RBF est pour la carte $design_board, pas $BOARD"
    DTB="${DTB:-$BOARD_DTB}"
    DTB_PATH="$DTB_DIR/$DTB"
    [[ -f "$DTB_PATH" ]] || die "$DTB_PATH absent : écrire le dts du design puis lancer scripts/build-kernel.sh, ou choisir un autre DTB="
    info "Carte : $BOARD, DTB : $DTB"
}

# Garde-fous avant d'effacer un vrai périphérique
check_device() {
    [[ -b "$DEVICE" ]] || die "$DEVICE n'est pas un périphérique bloc"
    [[ "$(lsblk -dno TYPE "$DEVICE")" == disk ]] \
        || die "$DEVICE n'est pas un disque entier (donner /dev/sdX, pas /dev/sdX1)"

    local rm tran size_b
    rm="$(lsblk -dno RM "$DEVICE" | tr -d ' ')"
    tran="$(lsblk -dno TRAN "$DEVICE" | tr -d ' ')"
    size_b="$(lsblk -bdno SIZE "$DEVICE")"
    [[ "$rm" == 1 || "$tran" == usb || "$DEVICE" == /dev/mmcblk* ]] \
        || die "$DEVICE n'est ni amovible, ni USB, ni un lecteur SD : refusé"
    (( size_b <= 256 * 1024 ** 3 )) || die "$DEVICE fait plus de 256 Go : est-ce vraiment la carte SD ?"

    # aucune partition du disque ne doit porter un système de fichiers du PC
    local mnt
    while read -r mnt; do
        case "$mnt" in
            ""|/media/*|/run/media/*|/mnt*) ;;
            *) die "$DEVICE contient un système monté sur $mnt : refusé" ;;
        esac
    done < <(lsblk -nro MOUNTPOINT "$DEVICE")

    echo
    lsblk -o NAME,SIZE,TYPE,RM,TRAN,FSTYPE,LABEL,MOUNTPOINT,MODEL "$DEVICE"
    echo
    if [[ "$YES" != 1 ]]; then
        local answer
        read -rp "TOUT le contenu de $DEVICE va être effacé. Retapez « $DEVICE » pour confirmer : " answer
        [[ "$answer" == "$DEVICE" ]] || die "abandon"
    fi

    # démonte les partitions montées automatiquement par le bureau
    local p
    while read -r p mnt; do
        # if plutôt que && : sinon la fonction renvoie 1 (et set -e arrête le script)
        # quand la dernière partition n'est pas montée
        if [[ -n "$mnt" ]]; then info "Démontage de $p ($mnt)"; umount "$p"; fi
    done < <(lsblk -nrpo NAME,MOUNTPOINT "$DEVICE" | tail -n +2)
}

prepare_image() {
    info "Image $IMAGE ($IMAGE_SIZE)"
    mkdir -p "$(dirname "$IMAGE")"
    rm -f "$IMAGE"
    truncate -s "$IMAGE_SIZE" "$IMAGE"
    LOOPDEV="$(losetup -P --show -f "$IMAGE")"
    DEVICE="$LOOPDEV"
    info "Image attachée à $LOOPDEV"
}

partition() {
    info "Partitionnement de $DEVICE"
    wipefs -aq "$DEVICE"
    sfdisk -q "$DEVICE" <<EOF
label: dos
$(part "$DEVICE" 1) : start=4096,   size=520192, type=b
$(part "$DEVICE" 2) : start=524288,               type=83
$(part "$DEVICE" 3) : start=2048,   size=2048,   type=a2
EOF
    partprobe "$DEVICE" 2>/dev/null || true
    udevadm settle 2>/dev/null || true
    local i
    for i in 1 2 3; do
        [[ -b "$(part "$DEVICE" $i)" ]] || die "partition $(part "$DEVICE" $i) non apparue"
    done

    info "Systèmes de fichiers"
    mkfs.vfat -F 32 -n BOOT "$(part "$DEVICE" 1)" >/dev/null
    mkfs.ext4 -q -F -L rootfs "$(part "$DEVICE" 2)"
}

write_uboot() {
    info "U-Boot → $(part "$DEVICE" 3)"
    dd if="$UBOOT_SFP" of="$(part "$DEVICE" 3)" bs=64k oflag=sync status=none
}

fill_boot() {
    WORK="$(mktemp -d)"
    mkdir "$WORK/fat" "$WORK/ext4"
    info "Partition FAT : zImage, DTB, extlinux.conf (FDT $DTB)${RBF:+, soc_system.rbf}"
    mount "$(part "$DEVICE" 1)" "$WORK/fat"
    # tous les DTB de la carte : on change de DTB en éditant extlinux.conf
    cp "$ZIMAGE" "$DTB_DIR/${BOARD_DTB%.dtb}".dtb "$DTB_DIR/${BOARD_DTB%.dtb}"_*.dtb "$WORK/fat/"
    [[ -f "$WORK/fat/$DTB" ]] || cp "$DTB_PATH" "$WORK/fat/"
    [[ -n "$RBF" ]] && cp "$RBF" "$WORK/fat/soc_system.rbf"
    mkdir -p "$WORK/fat/extlinux"
    cat > "$WORK/fat/extlinux/extlinux.conf" <<EOF
LABEL Linux Default
    KERNEL ../zImage
    FDT ../$DTB
    APPEND $BOOTARGS
EOF
    umount "$WORK/fat"
}

fill_rootfs() {
    info "Partition ext4 : extraction de $(basename "$TARBALL")"
    mount "$(part "$DEVICE" 2)" "$WORK/ext4"
    local comp=-j
    command -v lbzip2 >/dev/null && comp="-Ilbzip2"
    tar -C "$WORK/ext4" "$comp" --numeric-owner --xattrs -xpf "$TARBALL"
    info "Synchronisation (peut être long sur une carte SD)"
    sync
    umount "$WORK/ext4"
}

finish() {
    sync
    if [[ -n "$LOOPDEV" ]]; then
        losetup -d "$LOOPDEV"; LOOPDEV=""
        [[ -n "${SUDO_UID:-}" ]] && chown "$SUDO_UID:$SUDO_GID" "$IMAGE"
        info "OK : $IMAGE"
        echo "Pour la flasher : sudo dd if=$IMAGE of=/dev/sdX bs=4M status=progress oflag=sync"
    else
        info "OK : $DEVICE prête, vous pouvez la retirer (sudo eject $DEVICE)"
    fi
}

check_inputs
if [[ -n "$DEVICE" ]]; then check_device; else prepare_image; fi
partition
write_uboot
fill_boot
fill_rootfs
finish
