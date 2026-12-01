# TP Linux embarqué et FPGA

Deux TP sur les cartes SoC-FPGA de Terasic :

| | Sujet | Carte |
|---|---|---|
| TP1 | [Système Linux, premiers modules en Rust, affichage sur le LCD](tp1/sujet.md) | DE10-Standard + VEEK-MT2S |
| TP2 | [Modules Rust pour l'affichage](tp2/sujet.md) | DE10-Standard + VEEK-MT2S ou DE10-Nano |

Documentation utile : [références Rust](references.md).

## Bitstreams du FPGA

Ils ne sont pas dans ce dépôt : téléchargez celui de votre carte sur Moodle, puis

```bash
scripts/add-rbf.sh ~/Téléchargements/ControlPanel-DE10-Standard.rbf
```

Le script vérifie le fichier et le range au bon endroit. Ne le mettez pas en ligne.

## Travailler avec ce dépôt

```bash
git clone https://github.com/cbares/DE10-tp-kernel-rust.git DE10-tp
cd DE10-tp
git switch -c travail          # votre branche ; main reste identique au dépôt
```

Faites un commit à chaque étape. Pour récupérer une mise à jour ou le TP suivant :

```bash
git switch main && git pull
git switch travail && git merge main
```

Les scripts de `scripts/` sont documentés dans [scripts/README.md](scripts/README.md), et
affichent leur aide avec `-h`. Ils se lancent depuis la racine du dépôt. Tout ce qu'ils
téléchargent et compilent va dans `emb/`, ignoré par git : prévoyez 8 Go. Gardez ce dossier après le
TP1 : le TP2 s'en sert.
