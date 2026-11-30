#!/usr/bin/env bash
# Reconstruit le noyau Linux (avec Rust), commun à la DE10-Nano et à la DE10-Standard :
#   1. vérifie les toolchains C (ARM) et Rust
#   2. télécharge le commit LINUX_COMMIT de linux-socfpga (sans l'historique) dans
#      emb/linux-socfpga s'il n'y est pas, crée la branche de travail et applique patches/linux/*.patch
#   3. configure : socfpga_defconfig + config/linux/*.config (sauvegarde l'ancien .config)
#   4. compile zImage, dtbs et modules, puis installe les modules dans emb/linux-modules
#
# Usage : scripts/build-kernel.sh [-h]
# Variables surchargeables : EMB, CROSS_COMPILE, LINUX_COMMIT, LINUX_BRANCH, LINUX_REPO, JOBS,
#   FULL=1 (premier lancement : clone complet, avec tout l'historique),
#   RUST=0 (sans Rust), KEEP_CONFIG=1 (garde le .config actuel, pas de defconfig)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EMB="${EMB:-$ROOT/emb}"
LINUX_DIR="$EMB/linux-socfpga"
FRAG_DIR="$ROOT/config/linux"
PATCH_DIR="$ROOT/patches/linux"
MODULES_DIR="$EMB/linux-modules"

LINUX_REPO="${LINUX_REPO:-https://github.com/altera-opensource/linux-socfpga.git}"
# commit de référence, dans la branche socfpga-7.1 d'Altera (tag local : tp-base)
LINUX_COMMIT="${LINUX_COMMIT:-ddb27efeebfa47b46e8bb74ea9385a9e383e74be}"
LINUX_BRANCH="${LINUX_BRANCH:-de10-nano-tp}"  # branche locale = base + patches
DEFCONFIG="socfpga_defconfig"
RUST="${RUST:-1}"
KEEP_CONFIG="${KEEP_CONFIG:-0}"
FULL="${FULL:-0}"
export ARCH=arm
export CROSS_COMPILE="${CROSS_COMPILE:-arm-linux-gnueabihf-}"
# Sans LOCALVERSION définie, setlocalversion ajoute « + » (arbre hors tag) même avec
# LOCALVERSION_AUTO désactivé : on la force (vide par défaut) pour obtenir « 7.1.0 ».
export LOCALVERSION="${LOCALVERSION:-}"
JOBS="${JOBS:-$(nproc)}"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mErreur :\033[0m %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 0
fi

check_toolchain() {
    info "Toolchain C : ${CROSS_COMPILE}gcc"
    command -v "${CROSS_COMPILE}gcc" >/dev/null \
        || die "${CROSS_COMPILE}gcc introuvable (sudo apt install gcc-arm-linux-gnueabihf, ou définir CROSS_COMPILE)"
    "${CROSS_COMPILE}gcc" --version | head -1
    if [[ "$RUST" == 1 ]]; then
        # rustup installe dans ~/.cargo/bin, souvent absent du PATH d'un script
        [[ -d "$HOME/.cargo/bin" ]] && PATH="$HOME/.cargo/bin:$PATH"
        command -v rustc >/dev/null   || die "rustc introuvable (installer rustup), ou relancer avec RUST=0"
        command -v bindgen >/dev/null || die "bindgen introuvable (cargo install --locked bindgen-cli)"
        info "Toolchain Rust : $(rustc --version), $(bindgen --version)"
    fi
}

fetch_sources() {
    if [[ -d "$LINUX_DIR/.git" ]]; then
        info "Sources déjà présentes : $LINUX_DIR"
    elif [[ "$FULL" == 1 ]]; then
        info "Clonage complet de linux-socfpga dans $LINUX_DIR (FULL=1, plus de 7 Go)"
        mkdir -p "$EMB"
        git clone --no-checkout "$LINUX_REPO" "$LINUX_DIR"
    else
        git init -q "$LINUX_DIR"
        git -C "$LINUX_DIR" remote add origin "$LINUX_REPO"
    fi
    cd "$LINUX_DIR"
    # après FULL=1, aucun fichier n'est encore extrait
    if [[ -n "$(git ls-files | head -1)" ]]; then
        [[ -z "$(git status --porcelain --untracked-files=no)" ]] \
            || die "modifications non commitées dans $LINUX_DIR, commitez-les ou mettez-les de côté (git stash)"
    fi

    # Le commit de base est fixe : une branche d'Altera avance, les patches ne s'appliqueraient plus
    if ! git cat-file -e "$LINUX_COMMIT^{commit}" 2>/dev/null; then
        # un seul commit, sauf dans un clone complet existant : --depth le tronquerait
        local depth=(--depth 1)
        if [[ "$FULL" == 1 ]]; then
            depth=()
        elif [[ -n "$(git rev-list -n 1 --all)" && "$(git rev-parse --is-shallow-repository)" == false ]]; then
            depth=()
        fi
        info "Téléchargement du noyau ($LINUX_COMMIT${depth[*]:+, sans historique})"
        git fetch "${depth[@]}" origin "$LINUX_COMMIT" \
            || die "échec du téléchargement : relancer le script"
    fi
    git tag -f tp-base "$LINUX_COMMIT" >/dev/null

    if git rev-parse -q --verify "refs/heads/$LINUX_BRANCH" >/dev/null; then
        info "Branche $LINUX_BRANCH existante : utilisée telle quelle (patches non réappliqués)"
        git merge-base --is-ancestor tp-base "$LINUX_BRANCH" \
            || die "la branche $LINUX_BRANCH ne part pas de $LINUX_COMMIT (LINUX_BRANCH=autre-nom pour en créer une)"
        git switch -q "$LINUX_BRANCH"
    else
        info "Création de $LINUX_BRANCH depuis $LINUX_COMMIT"
        git switch -q -c "$LINUX_BRANCH" tp-base
        shopt -s nullglob
        local patches=("$PATCH_DIR"/*.patch)
        if (( ${#patches[@]} )); then
            info "Application de ${#patches[@]} patch(s) depuis $PATCH_DIR"
            git am -3 "${patches[@]}" || die "échec de git am (corrigez puis 'git am --continue', ou 'git am --abort')"
        fi
    fi
    git log --oneline tp-base..HEAD
}

# Vérifie qu'une ligne de fragment se retrouve bien dans .config
check_fragment() {
    local f="$1" line sym
    while IFS= read -r line; do
        if [[ "$line" =~ ^CONFIG_ ]]; then
            grep -qxF -- "$line" .config || die "option non appliquée : $line (${f##*/})"
        elif [[ "$line" =~ ^#\ (CONFIG_[A-Za-z0-9_]+)\ is\ not\ set$ ]]; then
            sym="${BASH_REMATCH[1]}"
            ! grep -q "^$sym=" .config || die "option non désactivée : $sym (${f##*/})"
        fi
    done < "$f"
}

configure() {
    cd "$LINUX_DIR"
    if [[ "$KEEP_CONFIG" == 1 ]]; then
        [[ -f .config ]] || die "KEEP_CONFIG=1 mais pas de .config"
        info "Configuration actuelle conservée (KEEP_CONFIG=1)"
        make -s olddefconfig
    else
        if [[ -f .config ]]; then
            local bak
            bak=".config.bak-$(date +%Y%m%d-%H%M%S)"
            cp .config "$bak"
            info "Ancien .config sauvegardé dans $bak"
        fi
        shopt -s nullglob
        local frags=() f
        for f in "$FRAG_DIR"/*.config; do
            [[ "$RUST" != 1 && "$f" == *rust* ]] && continue
            frags+=("$f")
        done
        if [[ "$RUST" == 1 ]]; then
            info "Vérification de la toolchain Rust (make rustavailable)"
            make -s rustavailable || die "toolchain Rust non utilisable par le noyau (voir message ci-dessus), ou relancer avec RUST=0"
        fi
        info "Configuration : $DEFCONFIG + ${frags[*]##*/}"
        make -s "$DEFCONFIG"
        if (( ${#frags[@]} )); then
            scripts/kconfig/merge_config.sh -m .config "${frags[@]}" >/dev/null
            make -s olddefconfig
            for f in "${frags[@]}"; do check_fragment "$f"; done
        fi
    fi
    # garde-fou contre le piège .config en x86
    sed -n 3p .config | grep -q "Linux/arm " || die ".config n'est pas une configuration ARM : $(sed -n 3p .config)"
    info "$(sed -n 3p .config | sed 's/^# //'), RUST=$(grep -q '^CONFIG_RUST=y' .config && echo oui || echo non)"
}

build() {
    cd "$LINUX_DIR"
    info "Compilation zImage + dtbs + modules (-j$JOBS)"
    make -j"$JOBS" zImage dtbs modules
    info "Installation des modules dans $MODULES_DIR"
    rm -rf "$MODULES_DIR"
    make -s INSTALL_MOD_PATH="$MODULES_DIR" modules_install

    local dts=arch/arm/boot/dts/intel/socfpga
    local out=(arch/arm/boot/zImage "$dts"/socfpga_cyclone5_de10nano.dtb
               "$dts"/socfpga_cyclone5_de10nano_controlpanel.dtb
               "$dts"/socfpga_cyclone5_de10standard.dtb
               "$dts"/socfpga_cyclone5_de10standard_controlpanel.dtb)
    for f in "${out[@]}"; do
        [[ -f "$f" ]] || die "$f non généré"
    done
    info "OK, version $(make -s kernelrelease)"
    for f in "${out[@]}"; do
        printf '    %s (%s)\n' "$LINUX_DIR/$f" "$(du -h "$f" | cut -f1)"
    done
    echo "    modules : $MODULES_DIR/lib/modules/ (à copier dans le rootfs)"
    if grep -q '^CONFIG_RUST=y' .config; then
        find "$MODULES_DIR" -name 'rust_*.ko*' -printf '    module Rust : %P\n'
    fi
}

check_toolchain
fetch_sources
configure
build
