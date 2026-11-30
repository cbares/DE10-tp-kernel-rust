#!/usr/bin/env bash
# Reconstruit U-Boot pour la DE10-Nano ou la DE10-Standard (BOARD) :
#   1. télécharge le tag d'U-Boot (sans l'historique) dans emb/u-boot s'il n'y est pas
#   2. crée la branche de travail depuis le tag et applique patches/u-boot/*.patch
#   3. configure : defconfig de la carte (boards/<BOARD>.conf) + config/u-boot/*.config,
#      et l'adresse MAC du binôme
#   4. compile, vérifie u-boot-with-spl.sfp et le copie dans emb/u-boot-<BOARD>.sfp
#
# Usage : BINOME=12 scripts/build-uboot.sh
# Variables surchargeables :
#   BINOME  numéro du binôme (1 à 65535), unique sur le réseau : fixe l'adresse MAC
#   MAC     adresse MAC complète, à la place de BINOME (aa:bb:cc:dd:ee:ff)
#           L'adresse est gardée dans emb/mac-<BOARD>.txt : inutile de la redonner ensuite.
#   BOARD (de10-nano, ou de10-standard), EMB, CROSS_COMPILE, UBOOT_TAG, UBOOT_BRANCH,
#   UBOOT_REPO, JOBS,
#   FULL=1 (premier lancement : clone complet, avec tout l'historique)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMB="${EMB:-$ROOT/emb}"
UBOOT_DIR="$EMB/u-boot"
PATCH_DIR="$ROOT/patches/u-boot"
FRAG_DIR="$ROOT/config/u-boot"

# Carte : boards/<BOARD>.conf
BOARD="${BOARD:-de10-nano}"
[[ "$BOARD" =~ ^[a-z0-9-]+$ && -f "$ROOT/boards/$BOARD.conf" ]] \
    || { echo "Erreur : BOARD=$BOARD inconnue (cartes : $(cd "$ROOT/boards" && ls -- *.conf | sed 's/\.conf$//' | xargs))" >&2; exit 1; }
# shellcheck source=/dev/null
source "$ROOT/boards/$BOARD.conf"

UBOOT_REPO="${UBOOT_REPO:-https://github.com/u-boot/u-boot.git}"
UBOOT_TAG="${UBOOT_TAG:-v2026.10}"
UBOOT_BRANCH="${UBOOT_BRANCH:-de10-tp-${UBOOT_TAG#v}}"   # une branche par version
DEFCONFIG="$UBOOT_DEFCONFIG"
OUT="$EMB/u-boot-$BOARD.sfp"
export ARCH=arm
export CROSS_COMPILE="${CROSS_COMPILE:-arm-linux-gnueabihf-}"
JOBS="${JOBS:-$(nproc)}"
FULL="${FULL:-0}"

SPL_PART_SIZE=$((1024 * 1024))   # partition a2 de 1 Mo

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mErreur :\033[0m %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 0
fi

# Adresse MAC : MAC, sinon BINOME, sinon celle du lancement précédent
choose_mac() {
    local file="$EMB/mac-$BOARD.txt" mac
    if [[ -n "${MAC:-}" ]]; then
        mac="${MAC,,}"
    elif [[ -n "${BINOME:-}" ]]; then
        [[ "$BINOME" =~ ^[0-9]{1,5}$ ]] && (( 10#$BINOME >= 1 && 10#$BINOME <= 65535 )) \
            || die "BINOME=$BINOME : donner un numéro de 1 à 65535"
        mac="$(printf '%s:%02x:%02x' "$MAC_PREFIX" $((10#$BINOME >> 8)) $((10#$BINOME & 255)))"
    elif [[ -f "$file" ]]; then
        mac="$(<"$file")"
    else
        die "donner le numéro du binôme : BINOME=12 scripts/build-uboot.sh (ou MAC=aa:bb:cc:dd:ee:ff)"
    fi
    [[ "$mac" =~ ^([0-9a-f]{2}:){5}[0-9a-f]{2}$ ]] || die "adresse MAC invalide : $mac"
    (( (16#${mac:0:2} & 1) == 0 )) || die "$mac est une adresse multicast"
    [[ "$mac" != 00:00:00:00:00:00 ]] || die "adresse MAC nulle"

    mkdir -p "$EMB"
    echo "$mac" > "$file"
    MAC="$mac"
    MAC_DTSI="$(cd "$EMB" && pwd)/mac-$BOARD.dtsi"
    cat > "$MAC_DTSI" <<DTSI
/* Généré par build-uboot.sh, ajouté au dts de la carte (CONFIG_DEVICE_TREE_INCLUDES) */
&gmac1 {
	/* zéros dans socfpga.dtsi, lus par U-Boot avant local-mac-address */
	/delete-property/ mac-address;
	local-mac-address = [${mac//:/ }];
};
DTSI
    info "Adresse MAC : $MAC"
}

check_toolchain() {
    info "Toolchain : ${CROSS_COMPILE}gcc"
    command -v "${CROSS_COMPILE}gcc" >/dev/null \
        || die "${CROSS_COMPILE}gcc introuvable (sudo apt install gcc-arm-linux-gnueabihf, ou définir CROSS_COMPILE)"
    command -v fdtget >/dev/null || die "fdtget introuvable (sudo apt install device-tree-compiler)"
    "${CROSS_COMPILE}gcc" --version | head -1
}

fetch_sources() {
    if [[ -d "$UBOOT_DIR/.git" ]]; then
        info "Sources déjà présentes : $UBOOT_DIR"
    elif [[ "$FULL" == 1 ]]; then
        info "Clonage complet de U-Boot dans $UBOOT_DIR (FULL=1)"
        mkdir -p "$EMB"
        git clone --no-checkout "$UBOOT_REPO" "$UBOOT_DIR"
    else
        git init -q "$UBOOT_DIR"
        git -C "$UBOOT_DIR" remote add origin "$UBOOT_REPO"
    fi
    cd "$UBOOT_DIR"
    if ! git rev-parse -q --verify "refs/tags/$UBOOT_TAG" >/dev/null; then
        # un seul commit, sauf dans un clone complet existant : --depth le tronquerait
        local depth=(--depth 1)
        if [[ "$FULL" == 1 ]]; then
            depth=()
        elif [[ -n "$(git rev-list -n 1 --all)" && "$(git rev-parse --is-shallow-repository)" == false ]]; then
            depth=()
        fi
        info "Téléchargement de U-Boot ($UBOOT_TAG${depth[*]:+, sans historique})"
        git fetch --no-tags "${depth[@]}" origin tag "$UBOOT_TAG" \
            || die "échec du téléchargement : relancer le script"
    fi
}

prepare_branch() {
    cd "$UBOOT_DIR"
    # rien n'est encore extrait au premier lancement
    [[ -z "$(git ls-files | head -1)" || -z "$(git status --porcelain --untracked-files=no)" ]] \
        || die "modifications non commitées dans $UBOOT_DIR, commitez-les ou mettez-les de côté (git stash)"

    if git rev-parse -q --verify "refs/heads/$UBOOT_BRANCH" >/dev/null; then
        info "Branche $UBOOT_BRANCH existante : utilisée telle quelle (patches non réappliqués)"
        git merge-base --is-ancestor "$UBOOT_TAG" "$UBOOT_BRANCH" \
            || die "la branche $UBOOT_BRANCH ne part pas de $UBOOT_TAG"
        git switch -q "$UBOOT_BRANCH"
    else
        info "Création de $UBOOT_BRANCH depuis $UBOOT_TAG"
        git switch -q -c "$UBOOT_BRANCH" "$UBOOT_TAG"
        make -s mrproper   # fichiers compilés d'une autre version
        shopt -s nullglob
        local patches=("$PATCH_DIR"/*.patch)
        if (( ${#patches[@]} )); then
            info "Application de ${#patches[@]} patch(s) depuis $PATCH_DIR"
            git am -3 "${patches[@]}" || die "échec de git am (corrigez puis 'git am --continue', ou 'git am --abort')"
        fi
    fi
    git log --oneline "$UBOOT_TAG..HEAD"
}

configure() {
    cd "$UBOOT_DIR"
    info "Configuration : $DEFCONFIG"
    make -s "$DEFCONFIG"
    shopt -s nullglob
    local frags=("$FRAG_DIR"/*.config)
    if (( ${#frags[@]} )); then
        info "Fragments : ${frags[*]##*/}"
        scripts/kconfig/merge_config.sh -m .config "${frags[@]}" >/dev/null
        make -s olddefconfig
        # merge_config ne signale pas une option refusée par Kconfig : on vérifie
        local line
        for f in "${frags[@]}"; do
            while IFS= read -r line; do
                [[ "$line" =~ ^CONFIG_ ]] || continue
                grep -qxF -- "$line" .config || die "option non appliquée : $line (fragment ${f##*/})"
            done < "$f"
        done
    fi
    scripts/config --set-str DEVICE_TREE_INCLUDES "$MAC_DTSI"
    make -s olddefconfig
}

build() {
    cd "$UBOOT_DIR"
    info "Compilation (-j$JOBS)"
    make -j"$JOBS"
    local built
    built="$(fdtget -t bx u-boot.dtb /soc/ethernet@ff702000 local-mac-address)" \
        || die "pas d'adresse MAC dans u-boot.dtb"
    # fdtget n'écrit pas les zéros de tête (2 pour 02)
    [[ "$(printf '%02x:' $(sed 's/[^ ]*/0x&/g' <<<"$built"))" == "$MAC:" ]] \
        || die "adresse MAC de u-boot.dtb : $built au lieu de $MAC"
    local sfp="$UBOOT_DIR/u-boot-with-spl.sfp"
    [[ -f "$sfp" ]] || die "u-boot-with-spl.sfp non généré"
    local size
    size=$(stat -c %s "$sfp")
    (( size <= SPL_PART_SIZE )) || die "u-boot-with-spl.sfp ($size o) dépasse la partition a2 (1 Mo)"
    # l'arbre ne garde que la dernière carte compilée ; un SPL d'une autre carte ne démarre pas
    cp "$sfp" "$OUT"
    info "OK : $OUT ($size octets)"
    echo "Pour l'écrire sur la carte : sudo dd if=$OUT of=/dev/sdX3 bs=64k oflag=sync"
}

choose_mac
check_toolchain
fetch_sources
prepare_branch
configure
build
