#!/usr/bin/env bash
# Construit le rootfs Debian (armhf) pour la DE10-Nano, comme dans le TP1 :
#   1. debootstrap --foreign (1er stage), puis 2nd stage dans un chroot émulé (qemu binfmt)
#   2. dépôts (sécurité + updates), paquets : vim, locales, openssh-server, net-tools,
#      build-essential, device-tree-compiler
#   3. configuration : hostname, mot de passe root, fstab, locale, réseau DHCP, ssh root,
#      journal en RAM, autologin série, modules du noyau (emb/linux-modules s'il existe),
#      expand_rootfs.sh dans /usr/local/sbin
#   4. nettoyage et archive emb/rootfs.tar.bz2
# Les fichiers de config des paquets ne sont pas modifiés : tout va dans des *.d/de10*.
#
# Usage : sudo scripts/build-rootfs.sh [-h]   (se relance avec sudo si besoin)
# Variables : DE10_HOSTNAME (défaut de10-nano), ROOT_PASSWORD (demandé si absent),
#   SUITE (trixie), MIRROR, IFACES ("end0 eth0"), EXTRA_PACKAGES, EMB, LOCALE (en_US.UTF-8),
#   AUTOLOGIN=0 (pas d'autologin root sur ttyS0), RECOMMENDS=1 (installe les Recommends), FORCE=1 (efface et refait le rootfs),
#   NO_TAR=1 (pas d'archive)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMB="${EMB:-$ROOT/emb}"
ROOTFS="$EMB/rootfs"
TARBALL="$EMB/rootfs.tar.bz2"
MODULES_SRC="$EMB/linux-modules/lib/modules"
EXPAND_SRC="$ROOT/expand_rootfs.sh"

SUITE="${SUITE:-trixie}"
MIRROR="${MIRROR:-http://deb.debian.org/debian}"
DE10_HOSTNAME="${DE10_HOSTNAME:-de10-nano}"
IFACES="${IFACES:-end0 eth0}"
LOCALE="${LOCALE:-en_US.UTF-8}"
AUTOLOGIN="${AUTOLOGIN:-1}"
# haveged retiré : depuis Linux 5.6 le noyau fournit l'entropie lui-même (jitter entropy).
RECOMMENDS="${RECOMMENDS:-0}"
# Sans les Recommends, on demande explicitement ceux qui comptent :
#   dhcpcd-base    client DHCP d'ifupdown
#   libpam-systemd sessions ssh/console enregistrées dans systemd-logind
#   fdisk          sfdisk, utilisé par expand_rootfs.sh
PACKAGES="vim locales openssh-server net-tools build-essential device-tree-compiler ifupdown dhcpcd-base libpam-systemd fdisk ${EXTRA_PACKAGES:-}"
FORCE="${FORCE:-0}"
NO_TAR="${NO_TAR:-0}"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mErreur :\033[0m %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 0
fi

if [[ $EUID -ne 0 ]]; then
    exec sudo --preserve-env=EMB,SUITE,MIRROR,DE10_HOSTNAME,ROOT_PASSWORD,IFACES,EXTRA_PACKAGES,LOCALE,AUTOLOGIN,RECOMMENDS,FORCE,NO_TAR \
        "$0" "$@"
fi

check_host() {
    command -v debootstrap >/dev/null \
        || die "debootstrap absent : sudo apt install debootstrap debian-archive-keyring"
    local fmt=/proc/sys/fs/binfmt_misc/qemu-arm
    [[ -r "$fmt" ]] && grep -qx enabled "$fmt" \
        || die "émulation ARM absente (binfmt qemu-arm) : sudo apt install qemu-user qemu-user-binfmt"
    grep -q '^flags:.*F' "$fmt" \
        || die "binfmt qemu-arm sans drapeau F : l'émulateur ne sera pas visible dans le chroot"
    [[ -f "$EXPAND_SRC" ]] || die "$EXPAND_SRC absent"
    [[ "$DE10_HOSTNAME" =~ ^[a-zA-Z0-9-]+$ ]] || die "DE10_HOSTNAME invalide : $DE10_HOSTNAME"
    [[ "$LOCALE" =~ ^[a-zA-Z_]+\.UTF-8$ ]] || die "LOCALE invalide (attendu xx_YY.UTF-8) : $LOCALE"
}

ask_password() {
    [[ -n "${ROOT_PASSWORD:-}" ]] && return
    local p2
    read -rsp "Mot de passe root du rootfs : " ROOT_PASSWORD; echo
    read -rsp "Confirmation : " p2; echo
    [[ -n "$ROOT_PASSWORD" && "$ROOT_PASSWORD" == "$p2" ]] || die "mots de passe vides ou différents"
}

# --- montages du chroot, toujours défaits à la sortie -------------------------
MOUNTED=()
mount_chroot() {
    local m
    for m in proc sys dev dev/pts; do
        mountpoint -q "$ROOTFS/$m" && continue
        case $m in
            proc) mount -t proc proc "$ROOTFS/proc" ;;
            sys)  mount -t sysfs sys "$ROOTFS/sys" ;;
            *)    mount --bind "/$m" "$ROOTFS/$m" ;;
        esac
        MOUNTED+=("$ROOTFS/$m")
    done
}
umount_chroot() {
    local i
    for (( i=${#MOUNTED[@]}-1; i>=0; i-- )); do
        umount "${MOUNTED[i]}" || umount -l "${MOUNTED[i]}"
    done
    MOUNTED=()
    rm -f "$ROOTFS/usr/sbin/policy-rc.d"
}
trap umount_chroot EXIT

in_chroot() {
    LC_ALL=C DEBIAN_FRONTEND=noninteractive PATH=/usr/sbin:/usr/bin:/sbin:/bin \
        chroot "$ROOTFS" "$@"
}

# ------------------------------------------------------------------------------
debootstrap_rootfs() {
    if [[ -d "$ROOTFS" && "$FORCE" == 1 ]]; then
        findmnt -R "$ROOTFS" >/dev/null && die "des systèmes de fichiers sont montés dans $ROOTFS, démontez-les d'abord"
        info "FORCE=1 : suppression de $ROOTFS"
        rm -rf --one-file-system "$ROOTFS"
    fi
    if [[ -x "$ROOTFS/usr/bin/apt-get" && ! -d "$ROOTFS/debootstrap" ]]; then
        info "Rootfs existant et complet : debootstrap ignoré (FORCE=1 pour repartir de zéro)"
        return
    fi
    if [[ ! -d "$ROOTFS/debootstrap" ]]; then
        [[ ! -e "$ROOTFS" || -z "$(ls -A "$ROOTFS")" ]] \
            || die "$ROOTFS existe mais n'est pas un rootfs reconnu (relancer avec FORCE=1)"
        info "1er stage : debootstrap --foreign $SUITE (armhf)"
        mkdir -p "$ROOTFS"
        debootstrap --arch=armhf --foreign "$SUITE" "$ROOTFS" "$MIRROR"
    fi
    info "2nd stage (émulé, plusieurs minutes)"
    in_chroot /debootstrap/debootstrap --second-stage \
        || die "2nd stage en échec, voir $ROOTFS/debootstrap/debootstrap.log"
}

apt_sources() {
    info "Dépôts : $SUITE, $SUITE-updates, $SUITE-security (sources.list.d/debian.sources)"
    # debootstrap n'écrit qu'un sources.list « $SUITE main » (sans sécurité) : remplacé
    # par un fichier deb822. sources.list n'appartient à aucun paquet.
    rm -f "$ROOTFS/etc/apt/sources.list"
    mkdir -p "$ROOTFS/etc/apt/sources.list.d"
    cat > "$ROOTFS/etc/apt/sources.list.d/debian.sources" <<EOF
# Généré par build-rootfs.sh
Types: deb
URIs: $MIRROR
Suites: $SUITE $SUITE-updates
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://security.debian.org/debian-security
Suites: $SUITE-security
Components: main non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF

    local acf="$ROOTFS/etc/apt/apt.conf.d/90de10-no-recommends"
    if [[ "$RECOMMENDS" == 1 ]]; then
        rm -f "$acf"
    else
        info "apt : pas de paquets recommandés (apt.conf.d/90de10-no-recommends)"
        printf '// Généré par build-rootfs.sh : rootfs léger pour la carte SD\nAPT::Install-Recommends "false";\n' > "$acf"
    fi
}

install_packages() {
    mount_chroot
    # empêche les services (sshd...) de démarrer dans le chroot
    printf '#!/bin/sh\nexit 101\n' > "$ROOTFS/usr/sbin/policy-rc.d"
    chmod +x "$ROOTFS/usr/sbin/policy-rc.d"
    info "Paquets : $PACKAGES"
    in_chroot apt-get update
    # locale à générer, fournie à debconf : c'est le paquet locales qui met à jour
    # /etc/locale.gen (et elle survit aux mises à jour, contrairement à un localedef)
    printf 'locales locales/locales_to_be_generated multiselect %s UTF-8\nlocales locales/default_environment_locale select %s\n' \
        "$LOCALE" "$LOCALE" | in_chroot debconf-set-selections
    # shellcheck disable=SC2086
    in_chroot apt-get install -y $PACKAGES
    in_chroot apt-get upgrade -y
}

configure() {
    info "Configuration : hostname $DE10_HOSTNAME"
    echo "$DE10_HOSTNAME" > "$ROOTFS/etc/hostname"
    cat > "$ROOTFS/etc/hosts" <<EOF
127.0.0.1	localhost
127.0.1.1	$DE10_HOSTNAME
::1		localhost ip6-localhost ip6-loopback
EOF

    info "Mot de passe root"
    printf 'root:%s\n' "$ROOT_PASSWORD" | in_chroot chpasswd

    # /tmp n'y figure plus : en trixie c'est déjà un tmpfs (unité systemd tmp.mount)
    info "fstab"
    cat > "$ROOTFS/etc/fstab" <<'EOF'
# Généré par build-rootfs.sh
/dev/mmcblk0p2	/	ext4	defaults,noatime	0	1
EOF

    # La locale est générée à l'installation du paquet locales grâce aux réponses debconf
    # (voir install_packages). Sur un rootfs existant, locales.config relit
    # /etc/locale.gen et ignore ces réponses : on vérifie donc le résultat.
    info "Locale $LOCALE"
    local want="${LOCALE%.UTF-8}.utf8"
    in_chroot locale -a | grep -x "$want" >/dev/null \
        || die "locale $LOCALE non générée (rootfs existant) : dans le chroot, dpkg-reconfigure locales, ou FORCE=1"
    in_chroot update-locale "LANG=$LOCALE"

    # Pas de « systemctl enable serial-getty@ttyS0 » : systemd-getty-generator lance
    # automatiquement un getty sur la console du noyau (console=ttyS0 / stdout-path).
    local gdir="$ROOTFS/etc/systemd/system/serial-getty@ttyS0.service.d"
    if [[ "$AUTOLOGIN" == 1 ]]; then
        info "Autologin root sur ttyS0 (serial-getty@ttyS0.service.d/autologin.conf)"
        mkdir -p "$gdir"
        cat > "$gdir/autologin.conf" <<'EOF'
# Généré par build-rootfs.sh : connexion root automatique sur la console série
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-f -- \\u' --autologin root --noreset --noclear --keep-baud 115200,57600,38400,9600 - ${TERM}
EOF
    else
        rm -f "$gdir/autologin.conf"
        rmdir --ignore-fail-on-non-empty "$gdir" 2>/dev/null || true
    fi

    info "Journal systemd en RAM (journald.conf.d/de10.conf)"
    mkdir -p "$ROOTFS/etc/systemd/journald.conf.d"
    cat > "$ROOTFS/etc/systemd/journald.conf.d/de10.conf" <<'EOF'
# Généré par build-rootfs.sh : journal en RAM pour ménager la carte SD (perdu au reboot)
[Journal]
Storage=volatile
RuntimeMaxUse=16M
EOF

    info "Réseau DHCP sur : $IFACES (interfaces.d/de10)"
    # /etc/network/interfaces (fourni par ifupdown) n'est pas modifié : il doit
    # seulement inclure interfaces.d, et ne pas déjà définir lo.
    local ifile="$ROOTFS/etc/network/interfaces"
    grep -qE '^source(-directory)? +/etc/network/interfaces\.d' "$ifile" 2>/dev/null \
        || die "$ifile n'inclut pas /etc/network/interfaces.d, interfaces.d/de10 serait ignoré"
    mkdir -p "$ROOTFS/etc/network/interfaces.d"
    local i f dup=""
    for f in "$ifile" "$ROOTFS"/etc/network/interfaces.d/*; do
        [[ -f "$f" && "$f" != */interfaces.d/de10 ]] || continue
        for i in lo $IFACES; do
            grep -qE "^iface +$i " "$f" && dup+="  $i dans ${f#"$ROOTFS"}"$'\n'
        done
    done
    [[ -z "$dup" ]] || die "interfaces déjà définies ailleurs (doublons avec interfaces.d/de10) :"$'\n'"$dup"
    {
        echo "# Généré par build-rootfs.sh"
        printf 'auto lo\niface lo inet loopback\n\n'
        for i in $IFACES; do
            printf 'allow-hotplug %s\niface %s inet dhcp\n\n' "$i" "$i"
        done
    } > "$ROOTFS/etc/network/interfaces.d/de10"

    info "sshd : PermitRootLogin yes (sshd_config.d/de10.conf)"
    # /etc/ssh/sshd_config n'est pas modifié. Il inclut sshd_config.d/*.conf en tête,
    # et sshd garde la PREMIÈRE valeur rencontrée : le drop-in l'emporte.
    local sfile="$ROOTFS/etc/ssh/sshd_config"
    grep -qE '^Include +/etc/ssh/sshd_config\.d/\*\.conf' "$sfile" \
        || die "$sfile n'inclut pas sshd_config.d/*.conf, de10.conf serait ignoré"
    mkdir -p "$ROOTFS/etc/ssh/sshd_config.d"
    rm -f "$ROOTFS/etc/ssh/sshd_config.d/10-root-login.conf"   # ancien nom
    printf '# Généré par build-rootfs.sh\nPermitRootLogin yes\n' > "$ROOTFS/etc/ssh/sshd_config.d/de10.conf"

    info "expand_rootfs.sh (/usr/local/sbin)"
    install -D -o root -g root -m 755 "$EXPAND_SRC" "$ROOTFS/usr/local/sbin/expand_rootfs.sh"

    if [[ -d "$MODULES_SRC" ]]; then
        info "Modules du noyau : $(ls "$MODULES_SRC" | tr '\n' ' ')"
        mkdir -p "$ROOTFS/usr/lib/modules"
        cp -a "$MODULES_SRC"/. "$ROOTFS/usr/lib/modules/"
    else
        info "Pas de modules dans $MODULES_SRC (lancer scripts/build-kernel.sh avant pour les inclure)"
    fi
}

clean_and_pack() {
    info "Nettoyage"
    in_chroot apt-get clean
    rm -rf "$ROOTFS"/var/lib/apt/lists/*
    umount_chroot
    findmnt -R "$ROOTFS" >/dev/null && die "$ROOTFS a encore des montages, archive non créée"

    [[ "$NO_TAR" == 1 ]] && { info "NO_TAR=1 : pas d'archive"; return; }
    info "Archive $TARBALL"
    local comp=-j
    command -v lbzip2 >/dev/null && comp="-Ilbzip2"
    tar -C "$ROOTFS" "$comp" --numeric-owner --xattrs -cpf "$TARBALL" .
    [[ -n "${SUDO_UID:-}" ]] && chown "$SUDO_UID:$SUDO_GID" "$TARBALL"
    info "OK : $TARBALL ($(du -h "$TARBALL" | cut -f1))"
}

check_host
ask_password
debootstrap_rootfs
apt_sources
install_packages
configure
clean_and_pack
