# DE10-system

Scripts qui refont les étapes du [TP1](https://github.com/lfiack/ENSEA_3ESE_socfpga_public/blob/main/tp/tp1.md) pour la
cartes **Terasic DE10-Nano** et **DE10-Standard** (avec la carte fille VEEK-MT2S) : U-Boot, noyau Linux (avec Rust), rootfs Debian, bitstream
FPGA et carte SD.

Les sources et les fichiers générés sont dans `emb/` (ignoré par git). Ce qui est propre
à ce projet est versionné à côté : patches, fragments de configuration, bitstreams et
scripts. Les scripts reconstruisent tout `emb/`, à condition d'avoir d'abord exporté en
patches les commits faits dans `emb/u-boot` et `emb/linux-socfpga`
(voir [Modifier U-Boot ou le noyau](#modifier-u-boot-ou-le-noyau)).

## Source

Ce projet part des sujets de TP SoC-FPGA de l'ENSEA :
[lfiack/ENSEA_3ESE_socfpga_public](https://github.com/lfiack/ENSEA_3ESE_socfpga_public)
(version utilisée : `eb90d9d`), eux-mêmes inspirés du tutoriel
[zangman/de10-nano](https://github.com/zangman/de10-nano). Ce dépôt n'est pas inclus ici ;
les scripts n'en ont pas besoin. Pour avoir les sujets à côté (dossier ignoré par git) :

```bash
git clone https://github.com/lfiack/ENSEA_3ESE_socfpga_public.git
```

## En bref

```bash
BINOME=12 scripts/build-uboot.sh                # emb/u-boot-de10-nano.sfp
scripts/build-kernel.sh                         # zImage, dtb, modules
DE10_HOSTNAME=de10-xx scripts/build-rootfs.sh   # emb/rootfs.tar.bz2   (sudo)
scripts/build-sdcard.sh /dev/sdX                # carte SD complète    (sudo)
```

Pour la DE10-Standard, ajouter `BOARD=de10-standard` aux commandes `build-uboot.sh` et
`build-sdcard.sh` (défaut : `de10-nano`). Le noyau et le rootfs sont communs. Utiliser le U-Boot
d'une carte sur l'autre est à éviter : il contient les réglages de la DDR et des broches.

La carte démarre avec le design FPGA ControlPanel. Pour un autre design, ajouter
`FPGA=MonDesign` à la dernière commande ; `FPGA=` (vide) pour ne pas programmer le FPGA.

Avant le premier démarrage, [régler SW10](#réglage-de-sw10-msel) : avec le réglage du TP1
(tout sur ON), le bitstream ControlPanel n'est pas chargé et Linux se bloque.

Chaque script de `scripts/` affiche son aide avec `-h`. Les options se passent en variables
d'environnement, par exemple `RUST=0 scripts/build-kernel.sh`.

## Prérequis (Ubuntu)

```bash
sudo apt install git build-essential bc bison flex libssl-dev libgnutls28-dev \
    gcc-arm-linux-gnueabihf device-tree-compiler python3-setuptools swig \
    debootstrap debian-archive-keyring qemu-user qemu-user-binfmt \
    fdisk dosfstools e2fsprogs parted lbzip2
```

Les scripts font des commits (`git am`) : configurer une fois `git config --global user.name` et
`user.email`.

Pour les programmes clients en Rust : `rustup target add armv7-unknown-linux-gnueabihf`. Celui du TP1
télécharge la bibliothèque `libc` sur crates.io à la première compilation.

Pour le support Rust du noyau : `rustup`, puis `rustup component add rust-src` et
`cargo install --locked bindgen-cli`, ainsi que `clang`.

Les scripts fixent eux-mêmes `ARCH=arm` et `CROSS_COMPILE`. Pour taper des commandes
`make` à la main, faire d'abord `source env.sh` dans le terminal, sinon `make` utilise le
gcc et l'architecture x86 du PC. `env.sh` définit aussi `LOCALVERSION` (vide), pour que le
noyau s'appelle `7.1.0` et non `7.1.0+`, et ajoute `~/.cargo/bin` au `PATH` pour Rust.

## Organisation

```
scripts/          build-uboot.sh, build-kernel.sh, build-rootfs.sh, build-sdcard.sh,
                  add-fpga-design.sh
boards/           une carte par fichier : defconfig U-Boot, DTB, design FPGA par défaut
patches/u-boot/   commits appliqués sur U-Boot v2026.10 (lecture d'U-Boot par le SPL)
patches/linux/    commits appliqués sur linux-socfpga (DE10-Nano, DE10-Standard, ControlPanel)
config/u-boot/    fragments Kconfig ajoutés au defconfig (FPGA, démarrage, partition a2)
config/linux/     fragments Kconfig du noyau (options du TP, Rust, pilotes ControlPanel)
fpga/             bitstreams, un dossier par design avec son origine (ControlPanel)
expand_rootfs.sh  agrandit le rootfs, à lancer sur la carte (installé par build-rootfs.sh)
tp1/ tp2/         sujets, modules noyau en Rust (hors de l'arbre du noyau) et programmes clients
references.md     documentation Rust pour les étudiants (noyau, libc, std)
env.sh            ARCH, CROSS_COMPILE, LOCALVERSION et PATH pour les commandes manuelles
emb/              sources et résultats (non versionné)
```

## build-uboot.sh

1. Télécharge le tag d'U-Boot dans `emb/u-boot`, sans l'historique, s'il n'y est pas.
2. Crée la branche `de10-tp-2026.10` depuis `v2026.10` et y applique `patches/u-boot/*.patch`.
   Si la branche existe déjà, elle est utilisée telle quelle.
3. Lance le defconfig de la carte (`boards/<BOARD>.conf`), puis ajoute `config/u-boot/*.config`. Le script
   vérifie que chaque option a bien été prise en compte.
4. Compile, puis vérifie que `u-boot-with-spl.sfp` tient dans la partition `a2` (1 Mo)
   et le copie dans `emb/u-boot-<BOARD>.sfp`, que prend `build-sdcard.sh`.

Variables : `BINOME`, `MAC`, `BOARD`, `CROSS_COMPILE` (`arm-linux-gnueabihf-`), `UBOOT_TAG`, `UBOOT_BRANCH`,
`UBOOT_REPO`, `JOBS`, `FULL=1` (premier lancement : clone complet).

Ce que contient cet U-Boot :
- **adresse MAC du binôme** : `BINOME=12` donne `02:45:4e:4e:00:0c` sur DE10-Nano et
  `02:45:4e:53:00:0c` sur DE10-Standard. Le numéro doit être unique
  sur le réseau (groupes compris : par exemple 112 et 212). `MAC=aa:bb:cc:dd:ee:ff` impose une
  autre adresse. Elle est gardée dans `emb/mac-<BOARD>.txt` pour les lancements suivants. Le script
  l'ajoute au device tree d'U-Boot (`emb/mac-<BOARD>.dtsi`, `CONFIG_DEVICE_TREE_INCLUDES`), et U-Boot
  la transmet à Linux. Pour changer d'adresse, recompiler puis réécrire le `.sfp` sur p3 ;
- **`PREBOOT`** : avant l'autoboot, si `soc_system.rbf` est sur la partition FAT, U-Boot
  programme le FPGA (`fpga load`) puis, seulement en cas de succès, active les ponts
  HPS↔FPGA (`bridge enable`). Il affiche `FPGA ready` ou `FPGA programming FAILED` ;
- **`BOOTCOMMAND`** : `run distro_bootcmd`, qui cherche `extlinux/extlinux.conf`. U-Boot
  2026.10 n'en définit plus par défaut ;
- **lecture d'U-Boot par le SPL** : dans la partition de type `a2`, après les 4 copies du SPL.
  U-Boot 2026.10 lirait un secteur absolu de la carte, et le décalage y est désactivé par
  erreur (patch `0001`). Symptôme : la console s'arrête sur `Trying to boot from MMC1`.

Changer de version : `UBOOT_TAG=v20xx.yy scripts/build-uboot.sh` crée une nouvelle branche
`de10-tp-20xx.yy`, à partir des mêmes patches.

## build-kernel.sh

1. Vérifie les toolchains C et Rust (`make rustavailable`).
2. Télécharge un commit précis de `linux-socfpga` (`LINUX_COMMIT`, branche `socfpga-7.1`), sans
   l'historique : 277 Mo au lieu de 7 Go. Il reçoit le tag `tp-base`. Le script crée ensuite
   la branche `de10-nano-tp` et y applique `patches/linux/*.patch`. Si la branche existe déjà, elle
   est utilisée telle quelle : un patch ajouté ensuite est à appliquer avec `git am -3`.
3. Sauvegarde l'ancien `.config` dans `.config.bak-<date>`, puis lance `socfpga_defconfig`
   et ajoute `config/linux/*.config`. Le script vérifie les options et que la config est
   bien ARM.
4. Compile `zImage`, `dtbs` et `modules`, puis installe les modules dans `emb/linux-modules/`.

Variables :
- `RUST=0` : compile sans Rust ;
- `KEEP_CONFIG=1` : garde le `.config` actuel, par exemple après un `menuconfig`
  (les fragments de `config/linux/` ne sont alors pas appliqués) ;
- `FULL=1` : au premier lancement, clone complet (historique de toutes les branches). Pour
  récupérer l'historique plus tard : `git fetch --unshallow origin` ;
- `LINUX_REPO` : copie du dépôt sur le réseau local. Y activer
  `uploadpack.allowAnySHA1InWant`, ou le commit peut être refusé ;
- `LINUX_COMMIT`, `LINUX_BRANCH`, `LOCALVERSION`, `JOBS`.

Changer de version : donner un autre `LINUX_COMMIT` et un autre `LINUX_BRANCH`.

Résultats :
- `arch/arm/boot/zImage` ;
- `arch/arm/boot/dts/intel/socfpga/socfpga_cyclone5_de10nano.dtb` (HPS seul) ;
- `socfpga_cyclone5_de10nano_controlpanel.dtb`, au même endroit (HPS + IP du design
  ControlPanel, [voir plus bas](#design-fpga-controlpanel)) ;
- les modules d'exemple Rust `rust_minimal.ko` et `rust_print.ko`.

## Modules noyau en Rust

Les modules se compilent **sur le PC**, pas sur la carte : il faut exactement le `rustc` qui
a compilé le noyau, et l'arbre du noyau déjà compilé avec Rust (`build-kernel.sh`).
Chaque module a son dossier et son `Makefile`. Par exemple, avec `tp1/hello_rust` :

```bash
source env.sh
make -C tp1/hello_rust
scp tp1/hello_rust/hello_rust.ko root@<ip>:
```

Puis sur la carte :

```bash
insmod hello_rust.ko; dmesg | tail -1     # hello_rust: Bonjour depuis Rust
rmmod hello_rust; dmesg | tail -1         # hello_rust: Au revoir
```

- Pour créer un module `mon_module.rs`, copier ce `Makefile` et y remplacer `hello_rust.o`.
- `make -C tp1/hello_rust clean` supprime les fichiers générés.
- Après un nouveau `build-kernel.sh`, mettre à jour le `zImage` et les modules de la carte,
  et recompiler ses propres modules. `modinfo -F vermagic hello_rust.ko` doit commencer par
  la version que donne `uname -r` sur la carte.

## build-rootfs.sh (sudo)

Construit un Debian `trixie` armhf dans `emb/rootfs` (en émulation qemu) puis l'archive
dans `emb/rootfs.tar.bz2`. Le mot de passe root est demandé au début.

Ce que fait le script :
- `debootstrap --foreign`, puis le second stage dans un chroot. Pendant l'installation,
  `/proc`, `/sys`, `/dev` et `/dev/pts` sont montés, puis toujours démontés.
- Il ajoute les dépôts `trixie-updates` et `trixie-security`, installe les paquets sans
  les Recommends, puis lance `apt upgrade`.
- Il ne modifie aucun fichier de configuration d'un paquet. Tout va dans des répertoires
  `*.d` :

| Réglage | Fichier |
|---|---|
| DHCP sur `end0` et `eth0` | `/etc/network/interfaces.d/de10` |
| `PermitRootLogin yes` | `/etc/ssh/sshd_config.d/de10.conf` |
| autologin root sur `ttyS0` | `/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf` |
| journal en RAM | `/etc/systemd/journald.conf.d/de10.conf` |
| pas de Recommends | `/etc/apt/apt.conf.d/90de10-no-recommends` |
| dépôts | `/etc/apt/sources.list.d/debian.sources` |
| locale `en_US.UTF-8` | via debconf + `update-locale` |

- Il installe `expand_rootfs.sh` dans `/usr/local/sbin`
  ([Agrandir le rootfs](#agrandir-le-rootfs)).
- Il copie aussi les modules de `emb/linux-modules` s'ils existent. Lancer donc
  `build-kernel.sh` avant ce script.

Variables :
- `DE10_HOSTNAME` (`de10-nano`) et `ROOT_PASSWORD`, demandé s'il n'est pas défini ;
- `FORCE=1` : efface le rootfs et repart de zéro ;
- `AUTOLOGIN=0`, `RECOMMENDS=1`, `EXTRA_PACKAGES="..."`, `IFACES`, `LOCALE`, `SUITE`,
  `MIRROR`, `NO_TAR=1`.

Sur un rootfs existant (sans `FORCE=1`), le script le reconfigure. Il s'arrête si une
interface est déjà définie dans un autre fichier de `interfaces.d`.

## build-sdcard.sh (sudo)

| Partition | Secteurs | Type | Contenu |
|---|---|---|---|
| p3 | 2048 → 4095 (1 Mo) | `a2` | U-Boot + SPL, écrit avec `dd` |
| p1 | 4096 → 524287 (254 Mo) | FAT32 | `zImage`, les `.dtb` de la carte, `extlinux/extlinux.conf`, `soc_system.rbf` |
| p2 | 524288 → fin | ext4 | rootfs |

```bash
lsblk                              # repérer la carte
scripts/build-sdcard.sh /dev/sdX   # écrit directement sur la carte, qui est EFFACÉE
scripts/build-sdcard.sh            # ou crée emb/sdcard/sdcard.img, à flasher avec dd
```

Sur la carte, p2 prend toute la place disponible. L'image, elle, fait 2 Go : après l'avoir
flashée, [agrandir le rootfs](#agrandir-le-rootfs).

Garde-fous en mode carte. Le script refuse :
- une partition à la place du disque entier ;
- un disque qui n'est ni amovible, ni USB, ni un lecteur SD ;
- un disque de plus de 256 Go ;
- un disque dont une partition est montée hors de `/media`, `/run/media` ou `/mnt`.

Il demande ensuite de retaper le nom du périphérique pour confirmer (`YES=1` saute cette
étape).

Variables :
- `BOARD` : `de10-nano` (défaut) ou `de10-standard`. Un design prévu pour une autre carte
  (ligne `BOARD=` de son `design.conf`) est refusé ;
- `FPGA=MonDesign` : prend le rbf et le DTB de `fpga/MonDesign/` (par défaut, le ControlPanel
  de la carte) ; `FPGA=` (vide) pour ne pas programmer le FPGA ;
- `RBF=chemin/design.rbf` : un autre bitstream, prioritaire sur `FPGA` ;
- `DTB` : le DTB démarré par `extlinux.conf`. Par défaut, celui du `design.conf` placé à
  côté du rbf, sinon celui de la carte sans IP FPGA. Tous les DTB de la
  carte sont copiés : pour en changer, il suffit d'éditer la ligne `FDT` de
  `extlinux/extlinux.conf` sur la carte ;
- `BOOTARGS`, `IMAGE`, `IMAGE_SIZE` (`2G`).

## Agrandir le rootfs

Inutile si `build-sdcard.sh` a écrit directement sur la carte. Après avoir flashé l'image,
sur la carte et en root :

```bash
expand_rootfs.sh
```

Le script étend p2 jusqu'à la fin de la carte (`sfdisk`), donne la nouvelle taille au noyau
(`partx`), puis agrandit l'ext4 (`resize2fs`), le tout sans redémarrer. Il ne change pas le
début de p2, refuse de tourner si la racine n'est pas `/dev/mmcblk0p2`, et peut être relancé
sans risque.

Pour l'ajouter à une carte déjà en service :

```bash
scp expand_rootfs.sh root@<ip>:/usr/local/sbin/
```

## Réglage de SW10 (MSEL)

Les interrupteurs SW10 fixent le format de bitstream accepté par le FPGA. À changer carte
éteinte :

| SW10 1 → 5 | MSEL[4:0] | Mode | rbf à utiliser |
|---|---|---|---|
| ON **OFF** ON **OFF** ON | `01010` | FPPx32, compression (réglage d'usine) | compressé : ControlPanel, et `add-fpga-design.sh` par défaut |
| tous sur ON | `00000` | FPPx16, sans compression (réglage du TP1) | non compressé : `blink.rbf` du TP4, ou `COMPRESS=0` |

SW10 est câblé de la même façon sur la DE10-Nano et la DE10-Standard. SW10.6 est sans effet. Si le rbf ne correspond pas au réglage :
- U-Boot affiche `Command 'load' failed: Error -6`, puis `FPGA programming FAILED` ;
- avec un DTB qui décrit des IP du FPGA (ControlPanel), Linux se bloque sans message après
  `Deasserting all peripheral resets`. Pour démarrer quand même, mettre
  `FDT ../socfpga_cyclone5_de10nano.dtb` dans `extlinux/extlinux.conf`.

Pour lire MSEL depuis U-Boot : `md.l ff706000 1`. Les bits 7 à 3 valent `01010` si l'octet
de poids faible est entre `50` et `57`, et `00000` s'il est entre `00` et `07`.

## Design FPGA ControlPanel

Le bitstream du design `Demonstrations/SoC_FPGA/ControlPanel` du CD Terasic est
`fpga/ControlPanel/soc_system.rbf`. Dans le dépôt des étudiants, il est absent : on l'installe avec
`scripts/add-rbf.sh fichier.rbf`, qui vérifie son empreinte. Le CD lui-même n'est pas dans le
dépôt. L'origine du rbf (chemin sur le CD, `.sof`, commande de conversion) et ses
empreintes sont dans `fpga/ControlPanel/README.md` et `SHA256SUMS`.
C'est le bitstream par défaut de `build-sdcard.sh` ; `design.conf` donne le DTB qui va avec.
Il est compressé : SW10 doit être sur ON OFF ON OFF ON ([SW10](#réglage-de-sw10-msel)).
Une fois chargé, `LED[0]` clignote.

Le DTB `socfpga_cyclone5_de10nano_controlpanel.dtb` (patch `patches/linux/0002-*`) décrit
les IP de ce design sur le pont lightweight (`0xff200000`) :

| IP | Adresse | Sous Linux |
|---|---|---|
| sysid | `0xff201000` | `/sys/bus/platform/devices/ff201000.sysid/sysid/{id,timestamp}` (id attendu : 2899645186) |
| JTAG UART | `0xff202000` | `/dev/ttyJ0` |
| 8 LEDs | `0xff203000` | `/sys/class/leds/fpga_led0` … `fpga_led7` (ou `tp1/leds`) |
| 4 interrupteurs | `0xff204000` | GPIO `SW0`–`SW3` (`gpioget`, `gpiomon --edges both`) |
| 2 boutons | `0xff205000` | GPIO `KEY0`, `KEY1`, actifs à l'état bas (`gpiomon --edges falling`), ou `tp2/4_key` |
| Interrupt Latency Counter | `0xff230000` | pas de pilote |
| Frame Reader VIP (HDMI, 1024x768) | `0xff231000` | modules de `tp2/` |

Les pilotes sysid, JTAG UART, du tactile et du LCD (DE10-Standard) sont activés par `config/linux/30-controlpanel.config`.
Pour les commandes `gpio*`, ajouter `EXTRA_PACKAGES=gpiod` à `build-rootfs.sh`.

Ce DTB ne doit être utilisé qu'avec le rbf ControlPanel chargé : si le FPGA n'est pas
programmé ou si les ponts ne sont pas activés, l'accès à ces adresses peut bloquer le système.

### DE10-Standard + VEEK-MT2S

Même principe, avec `fpga/ControlPanel-DE10-Standard/` et
`socfpga_cyclone5_de10standard_controlpanel.dtb` (patches `0003` à `0008`). Les 10 LED
(`fpga_led0` à `fpga_led9`), les 10 interrupteurs et les 4 boutons sont aux mêmes adresses que
sur la DE10-Nano. Le Frame Reader est en **800x480** (LCD), avec le pilote `altvipfb` du
noyau (patch `0006`) : `/dev/fb0` et console texte sur le LCD. Les modules de `tp2/` s'y
attachent si `altvipfb` n'est pas démarré : ajouter `initcall_blacklist=altvipfb_driver_init` à la
ligne `APPEND` d'`extlinux.conf`. Pour voir aussi les messages du noyau sur le LCD, ajouter `console=tty0`
avant `console=ttyS0` dans la ligne `APPEND` d'`extlinux.conf`. Le tactile (FT5406) apparaît dans `/dev/input/` ; pour le tester,
ajouter `EXTRA_PACKAGES=evtest` à `build-rootfs.sh`, puis lancer `evtest` sur la carte. La caméra
et les capteurs sont décrits, sans pilote : les bus I2C de la caméra sont réservés au Nios II du
design. Pour reconnaître le bon bitstream : `timestamp` du
sysid à 1496460868 (l'`id` est le même que sur la DE10-Nano).

## Ajouter un design FPGA

```bash
scripts/add-fpga-design.sh /chemin/projet_quartus MonDesign
```

Le projet Quartus, déjà compilé, peut être n'importe où. Le script :
- vérifie que le projet cible bien le FPGA de la carte (`BOARD`) ;
- convertit le `.sof` avec `quartus_cpf` (dans le `PATH` ou `QUARTUS_ROOTDIR`). Sans
  Quartus, il recopie le `.rbf` du projet, sauf s'il est plus ancien que le `.sof` ;
- crée dans `fpga/MonDesign/` : `soc_system.rbf`, `SHA256SUMS`, `design.conf` (le DTB
  associé), `README.md` (origine, commit git, IP) et `quartus-soc_system.dts`, le dts de
  sopc2dts s'il existe (référence, non compilé).

Variables : `SOF`, `RBF`, `COMPRESS=0` (rbf non compressé, [SW10](#réglage-de-sw10-msel) tout
sur ON), `DTB`, `FORCE=1` (remplace un design existant, `README.md` compris,
mais garde `design.conf`). Le `README.md` généré contient le chemin absolu du projet.

Le dts du noyau reste à écrire :
1. créer `socfpga_cyclone5_de10nano_mondesign.dts` sur le modèle de celui de ControlPanel,
   et l'ajouter au `Makefile` du même dossier ;
2. committer sur `de10-nano-tp`, puis exporter le patch ([section suivante](#modifier-u-boot-ou-le-noyau)) ;
3. si besoin, activer les pilotes dans `config/linux/40-mondesign.config`.

Ensuite : `scripts/build-kernel.sh`, puis `FPGA=MonDesign scripts/build-sdcard.sh /dev/sdX`.

Le rbf ne contient pas la configuration du HPS (DDR, broches, horloges) : elle est dans le
SPL. Si elle diffère de celle du projet de base, régénérer les fichiers
`board/terasic/de10-nano/qts` de U-Boot.

## Modifier U-Boot ou le noyau

Les modifications se font par commits sur la branche de travail (`de10-tp-2026.10` pour
U-Boot, `de10-nano-tp` pour le noyau), puis on les exporte
en patches :

```bash
# U-Boot
cd emb/u-boot
git add <fichiers> && git commit -m "..."
git format-patch v2026.10..de10-tp-2026.10 -o ../../patches/u-boot/

# noyau
cd emb/linux-socfpga
git add <fichiers> && git commit -m "..."
git format-patch tp-base..de10-nano-tp -o ../../patches/linux/
```

Les scripts refusent de compiler tant qu'il reste des modifications non commitées. Si un
commit a changé de titre, supprimer l'ancien `.patch` : son nom n'est plus le même.

Pour une option Kconfig, il suffit d'ajouter une ligne dans un fichier de
`config/u-boot/` ou `config/linux/` : c'est plus simple que de refaire un `menuconfig`.

## Premier démarrage

```bash
minicom -D /dev/ttyUSB0          # console série, 115200 8N1
```

Le câble se branche sur **J4** (UART, FT232R). J13, de même forme, est l'USB-Blaster (JTAG).

- La console série se connecte automatiquement en root (autologin).
- Si un `saveenv` a déjà été fait sur cette carte, l'environnement U-Boot sauvegardé
  masque celui qui est compilé. Dans U-Boot, lancer `env default -a; saveenv`.
- Carte flashée depuis l'image : [agrandir le rootfs](#agrandir-le-rootfs).
- U-Boot doit afficher `--- FPGA ready ---`. Sinon, voir [SW10](#réglage-de-sw10-msel).
- Vérifications :
  - `ip link` : interface `end0`, avec la MAC du binôme (`emb/mac-<BOARD>.txt`) ;
  - `dmesg | grep dwc2` : USB OTG ;
  - `modprobe rust_minimal; dmesg | tail` : module Rust ;
  - `cat /sys/bus/platform/devices/ff201000.sysid/sysid/id` : `2899645186` (ControlPanel) ;
  - `echo 1 > /sys/class/leds/fpga_led1/brightness` : allume LED1 (ControlPanel ; LED0
    clignote déjà toute seule).
