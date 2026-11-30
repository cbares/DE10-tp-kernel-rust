#!/bin/sh
# Agrandit la partition racine de la DE10-Nano jusqu'à la fin de la carte SD, à chaud.
# À lancer en root SUR LA CARTE (installé dans /usr/local/sbin par build-rootfs.sh).
# Le début de la partition n'est pas modifié ; relancer le script est sans effet.
set -eu
export PATH="/usr/local/sbin:/usr/sbin:/sbin:$PATH"

DISK=/dev/mmcblk0
NUM=2
PART=${DISK}p$NUM

die() { echo "Erreur : $*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "à lancer en root"
for c in sfdisk partx resize2fs mountpoint; do
    command -v "$c" >/dev/null || die "commande $c introuvable"
done
# La racine doit être cette partition (évite de toucher au disque d'un PC)
dev="$(cat "/sys/class/block/${PART#/dev/}/dev" 2>/dev/null)" || die "$PART introuvable"
[ "$(mountpoint -d /)" = "$dev" ] || die "la racine n'est pas $PART"

echo "Extension de $PART jusqu'à la fin de $DISK"
# « , + » : début inchangé, taille maximale ; -N ne touche qu'à cette partition
echo ', +' | sfdisk --quiet --no-reread --force --no-tell-kernel -N "$NUM" "$DISK"
partx -u -n "$NUM" "$DISK" \
    || die "nouvelle taille non prise en compte : redémarrer, puis lancer resize2fs $PART"
resize2fs "$PART"
df -h /
