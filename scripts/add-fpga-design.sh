#!/usr/bin/env bash
# Ajoute le bitstream d'un projet Quartus (situé n'importe où) dans fpga/<Nom>/ :
#   soc_system.rbf          converti depuis le .sof (quartus_cpf), ou recopié
#   SHA256SUMS              empreinte du rbf
#   design.conf             DTB associé, lu par build-sdcard.sh (FPGA=<Nom>)
#   README.md               origine : projet, commit, .sof, Quartus, IP du pont
#   quartus-soc_system.dts  dts généré par sopc2dts s'il existe (référence uniquement)
#
# Usage : scripts/add-fpga-design.sh /chemin/projet_quartus [Nom]
#   Nom : lettres, chiffres, - et _ (défaut : nom du dossier du projet)
# Variables :
#   SOF=fichier.sof   s'il y en a plusieurs
#   RBF=fichier.rbf   recopie ce rbf au lieu de convertir le .sof
#   COMPRESS=0        rbf non compressé (défaut 1)
#   BOARD=carte       de10-nano (défaut) ou de10-standard
#   DTB=nom.dtb       défaut <DTB de la carte>_<nom>.dtb
#   FORCE=1           remplace un design existant (README.md compris ; design.conf gardé
#                     sauf si DTB est donné)
#   FPGA_DIR          défaut fpga/ à la racine du dépôt
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FPGA_DIR="${FPGA_DIR:-$ROOT/fpga}"
# Carte : boards/<BOARD>.conf
BOARD="${BOARD:-de10-nano}"
[[ "$BOARD" =~ ^[a-z0-9-]+$ && -f "$ROOT/boards/$BOARD.conf" ]] \
    || { echo "Erreur : BOARD=$BOARD inconnue (cartes : $(cd "$ROOT/boards" && ls -- *.conf | sed 's/\.conf$//' | xargs))" >&2; exit 1; }
# shellcheck source=/dev/null
source "$ROOT/boards/$BOARD.conf"
DEVICE_EXPECTED="$FPGA_DEVICE"
COMPRESS="${COMPRESS:-1}"
FORCE="${FORCE:-0}"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mAttention :\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mErreur :\033[0m %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -lt 1 || $# -gt 2 ]]; then
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    [[ "${1:-}" == -h || "${1:-}" == --help ]] && exit 0 || exit 1
fi

[[ -d "$1" ]] || die "$1 n'est pas un dossier"
PROJECT="$(cd "$1" && pwd)"
NAME="${2:-$(basename "$PROJECT")}"
[[ "$NAME" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || die "nom invalide : « $NAME » (lettres, chiffres, - et _ ; le donner en 2e argument)"
OUT="$FPGA_DIR/$NAME"

# valeur d'une affectation globale du .qsf
qsf_get() { sed -nE "s/^set_global_assignment -name $1 +\"?([^\"]*)\"?[[:space:]]*\$/\1/p" "$QSF" | tail -1 | tr -d '\r'; }

find_project() {
    shopt -s nullglob
    local qpf=("$PROJECT"/*.qpf)
    (( ${#qpf[@]} == 1 )) || die "il faut exactement un .qpf dans $PROJECT (trouvé : ${#qpf[@]})"
    local rev
    rev="$(sed -nE 's/^PROJECT_REVISION *= *"([^"]*)".*/\1/p' "${qpf[0]}" | head -1)"
    QSF="$PROJECT/${rev:-$(basename "${qpf[0]}" .qpf)}.qsf"
    [[ -f "$QSF" ]] || die "$QSF introuvable"

    DEVICE="$(qsf_get DEVICE)"
    [[ "$DEVICE" == "$DEVICE_EXPECTED" ]] \
        || die "le projet cible « $DEVICE », la carte $BOARD est un $DEVICE_EXPECTED : ce rbf ne marcherait pas"
    QUARTUS_VERSION="$(qsf_get LAST_QUARTUS_VERSION)"
    local outdir
    outdir="$(qsf_get PROJECT_OUTPUT_DIRECTORY)"
    OUTPUT="$PROJECT/${outdir:-.}"
    info "Projet : $QSF ($DEVICE, Quartus ${QUARTUS_VERSION:-?})"
}

find_sof() {
    if [[ -n "${SOF:-}" ]]; then
        [[ -f "$SOF" ]] || die "$SOF introuvable"
        SOF="$(realpath "$SOF")"
        return
    fi
    local sofs=("$OUTPUT"/*.sof)
    case ${#sofs[@]} in
        1) SOF="${sofs[0]}" ;;
        0) SOF="" ;;
        *) [[ -n "${RBF:-}" ]] && SOF="" || die "plusieurs .sof dans $OUTPUT : choisir avec SOF=..." ;;
    esac
}

find_quartus_cpf() {
    local d
    if command -v quartus_cpf >/dev/null; then
        command -v quartus_cpf
    elif [[ -n "${QUARTUS_ROOTDIR:-}" ]]; then
        for d in bin bin64; do
            [[ -x "$QUARTUS_ROOTDIR/$d/quartus_cpf" ]] && { echo "$QUARTUS_ROOTDIR/$d/quartus_cpf"; return; }
        done
    fi
    return 0
}

# Écrit $TMP/soc_system.rbf et CONVERSION (texte pour le README)
make_rbf() {
    local cpf rbfs
    cpf="$(find_quartus_cpf)"
    rbfs=("$OUTPUT"/*.rbf)
    if [[ -n "${RBF:-}" ]]; then
        [[ -f "$RBF" ]] || die "$RBF introuvable"
        RBF="$(realpath "$RBF")"
        info "Copie de $RBF"
        cp "$RBF" "$TMP/soc_system.rbf"
        CONVERSION="rbf recopié de \`$RBF\` (conversion faite hors de ce script)"
    elif [[ -n "$cpf" && -n "$SOF" ]]; then
        local comp=on
        [[ "$COMPRESS" == 1 ]] || comp=off
        info "Conversion de $(basename "$SOF") (compression $comp)"
        "$cpf" -c -o "bitstream_compression=$comp" "$SOF" "$TMP/soc_system.rbf" >"$TMP/cpf.log" 2>&1 \
            || { cat "$TMP/cpf.log" >&2; die "échec de quartus_cpf"; }
        CONVERSION="\`quartus_cpf -c -o bitstream_compression=$comp $(basename "$SOF") soc_system.rbf\`"
    elif (( ${#rbfs[@]} == 1 )); then
        # un .sof plus récent veut dire que le rbf n'est plus à jour
        [[ -z "$SOF" || ! "$SOF" -nt "${rbfs[0]}" ]] \
            || die "quartus_cpf introuvable et $(basename "${rbfs[0]}") est plus ancien que $(basename "$SOF") (RBF=... pour forcer)"
        warn "quartus_cpf ou .sof absent, pas de conversion : copie de ${rbfs[0]}"
        cp "${rbfs[0]}" "$TMP/soc_system.rbf"
        CONVERSION="rbf recopié de \`${rbfs[0]}\` (conversion faite hors de ce script)"
    elif [[ -z "$SOF" ]]; then
        die "ni .sof ni .rbf unique dans $OUTPUT : compiler le projet, ou donner SOF= ou RBF="
    else
        die "quartus_cpf introuvable (PATH ou QUARTUS_ROOTDIR) et pas de .rbf unique dans $OUTPUT : donner RBF="
    fi
    [[ -s "$TMP/soc_system.rbf" ]] || die "rbf vide"
}

# URL (sans identifiants) et commit du projet, s'il est sous git
git_origin() {
    # le .qsf doit être suivi : sinon on citerait un dépôt parent sans rapport
    git -C "$PROJECT" ls-files --error-unmatch "$QSF" >/dev/null 2>&1 || { echo "projet non suivi par git"; return 0; }
    git -C "$PROJECT" rev-parse -q --verify HEAD >/dev/null 2>&1 || { echo "dépôt git sans commit"; return 0; }
    local url commit dirty=""
    url="$(git -C "$PROJECT" remote get-url origin 2>/dev/null | sed -E 's#^([a-z+]+://)[^/@]*@#\1#' || true)"
    commit="$(git -C "$PROJECT" rev-parse --short=12 HEAD)"
    [[ -z "$(git -C "$PROJECT" status --porcelain -- . 2>/dev/null)" ]] || dirty=", avec des modifications non commitées"
    echo "${url:-dépôt local}, commit \`$commit\`$dirty"
}

# Table des IP d'un dts sopc2dts : 1re cellule de l'adresse = pont (0 h2f, 1 lightweight)
list_ips() {
    awk '
        /^\t\t\t[A-Za-z0-9_]+: [A-Za-z0-9_-]+@0x[0-9a-fA-F]+ \{/ {
            label = $1; sub(/:$/, "", label)
            addr = $2; sub(/.*@0x/, "", addr); n = length(addr)
            if (n > 8) { bridge = substr(addr, 1, n - 8); low = substr(addr, n - 7) }
            else       { bridge = "0"; low = addr }
            compat = ""; next
        }
        label != "" && /compatible = / {
            compat = $0; sub(/.*compatible = /, "", compat); sub(/;.*/, "", compat)
            gsub(/"/, "", compat)
            printf "%s\t%s\t%s\t%s\n", label, bridge, low, compat
            label = ""
        }
    ' "$1" | while IFS=$'\t' read -r label bridge low compat; do
        case "$bridge" in
            1) printf '| `%s` | lightweight | `0x%08x` | `%s` |\n' "$label" $((0xff200000 + 16#$low)) "$compat" ;;
            0) printf '| `%s` | h2f | `0x%08x` | `%s` |\n' "$label" $((0xc0000000 + 16#$low)) "$compat" ;;
            *) printf '| `%s` | %s | `0x%s` | `%s` |\n' "$label" "$bridge" "$low" "$compat" ;;
        esac
    done
}

write_readme() {
    local sof_line sof_sum=""
    if [[ -n "$SOF" ]]; then
        sof_line="\`$SOF\` ($(date -r "$SOF" +%d/%m/%Y))"
        sof_sum="$(sha256sum "$SOF" | cut -d' ' -f1)  $(basename "$SOF") (dans le projet)"
    else
        sof_line="absent du projet"
    fi
    {
        cat <<MD
# $NAME : soc_system.rbf

Bitstream ajouté par \`scripts/add-fpga-design.sh\`.

| | |
|---|---|
| Projet Quartus | \`$PROJECT\` |
| Git | $(git_origin) |
| Quartus | ${QUARTUS_VERSION:-inconnu} |
| FPGA | \`$DEVICE\` ($BOARD) |
| \`.sof\` | $sof_line |
| rbf | $CONVERSION |
| Ajouté le | $(date +%d/%m/%Y) |
| DTB associé | \`$DTB\` (voir \`design.conf\`) |

Empreintes SHA-256 (\`sha256sum -c SHA256SUMS\` vérifie la copie) :

\`\`\`
$(cd "$TMP" && sha256sum soc_system.rbf)
${sof_sum}
\`\`\`
MD
        if [[ -n "$DTS" ]]; then
            cat <<MD

## IP du FPGA

Relevées dans \`quartus-soc_system.dts\`, généré par sopc2dts. Ce fichier est une
référence pour écrire le dts du noyau ; il n'est ni compilé, ni copié sur la carte.

| IP | Pont | Adresse | compatible |
|---|---|---|---|
$(list_ips "$DTS")
MD
        fi
    } > "$TMP/README.md"
}

find_project
shopt -s nullglob
find_sof
[[ ! -e "$OUT" || "$FORCE" == 1 ]] || die "$OUT existe déjà (FORCE=1 pour le remplacer)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

make_rbf
# DTB : variable, sinon design.conf existant, sinon nom par défaut
if [[ -z "${DTB:-}" && -f "$OUT/design.conf" ]]; then
    DTB="$(sed -n 's/^DTB=//p' "$OUT/design.conf" | tail -1)"
fi
if [[ -z "${DTB:-}" ]]; then
    short="${NAME,,}"
    DTB="${BOARD_DTB%.dtb}_${short//-/_}.dtb"
fi
DTS=""
for f in "$PROJECT"/soc_system.dts "$PROJECT"/*.dts; do
    if [[ -f "$f" ]] && grep -q sopc2dts "$f"; then DTS="$f"; break; fi
done
write_readme
printf '# Carte et DTB de ce bitstream (build-sdcard.sh, FPGA=%s)\nBOARD=%s\nDTB=%s\n' "$NAME" "$BOARD" "$DTB" > "$TMP/design.conf"
(cd "$TMP" && sha256sum soc_system.rbf > SHA256SUMS)

# tout est prêt : écriture dans fpga/<Nom>
mkdir -p "$OUT"
rm -f "$OUT/quartus-soc_system.dts"
install -m 644 "$TMP"/{soc_system.rbf,SHA256SUMS,design.conf,README.md} "$OUT/"
[[ -z "$DTS" ]] || install -m 644 "$DTS" "$OUT/quartus-soc_system.dts"

info "OK : $OUT ($(stat -c %s "$OUT/soc_system.rbf") octets)"
[[ -n "$DTS" ]] || warn "pas de dts sopc2dts : prendre les adresses dans Platform Designer (Address Map)"
DTS_KERNEL="$ROOT/emb/linux-socfpga/arch/arm/boot/dts/intel/socfpga/${DTB%.dtb}.dts"
if [[ ! -f "$DTS_KERNEL" ]]; then
    echo "Reste à faire : écrire ${DTB%.dtb}.dts dans le noyau (voir README.md, « Ajouter un design FPGA »)"
fi
echo "Si le HPS de ce projet diffère (DDR, broches, horloges), régénérer aussi les fichiers qts de U-Boot."
echo "Carte SD : BOARD=$BOARD FPGA=$NAME scripts/build-sdcard.sh /dev/sdX"
