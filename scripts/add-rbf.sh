#!/usr/bin/env bash
# Installe un bitstream fourni à part (Moodle) dans fpga/<design>/soc_system.rbf.
# Le design est reconnu par l'empreinte du fichier (fpga/*/SHA256SUMS), pas par son nom.
#
# Usage : scripts/add-rbf.sh fichier.rbf...
#         scripts/add-rbf.sh                 liste les bitstreams attendus
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mErreur :\033[0m %s\n' "$*" >&2; exit 1; }

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
    exit 0
fi

sum_of()   { sha256sum < "$1" | cut -d' ' -f1; }
expected() { awk '$2 == "soc_system.rbf" { print $1 }' "$1"; }

shopt -s nullglob
sums=("$ROOT"/fpga/*/SHA256SUMS)
(( ${#sums[@]} )) || die "aucun design dans $ROOT/fpga"

if (( $# == 0 )); then
    for s in "${sums[@]}"; do
        rbf="$(dirname "$s")/soc_system.rbf"
        if [[ ! -f "$rbf" ]]; then state="absent"
        elif [[ "$(sum_of "$rbf")" == "$(expected "$s")" ]]; then state="installé"
        else state="INCORRECT (empreinte différente)"; fi
        printf '    %-32s %s\n' "$(basename "$(dirname "$s")")" "$state"
    done
    exit 0
fi

for f in "$@"; do
    [[ -f "$f" ]] || die "$f introuvable"
    sum="$(sum_of "$f")"
    found=""
    for s in "${sums[@]}"; do
        [[ "$(expected "$s")" == "$sum" ]] || continue
        found="$(dirname "$s")/soc_system.rbf"
        [[ "$f" -ef "$found" ]] || install -m 644 "$f" "$found"
        info "$f → ${found#"$ROOT/"}"
    done
    [[ -n "$found" ]] || die "$f n'est pas un bitstream attendu (téléchargement incomplet ?)"
done
