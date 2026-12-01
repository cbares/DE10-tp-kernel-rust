# TP1 : système Linux, premiers modules en Rust, affichage sur le LCD

Carte : **DE10-Standard + VEEK-MT2S**. Durée : 4 h.

À la fin de ce TP, votre carte démarre un Linux que vous avez compilé, le FPGA est programmé
au démarrage, votre premier pilote en Rust commande les LED, et votre programme dessine sur
le LCD.

Les premières étapes sont automatisées par les scripts de `scripts/`. **Lisez chaque script
avant de le lancer** : les questions portent sur ce qu'il fait. Profitez des compilations pour y
répondre.

Documentation Rust (noyau, `libc`, bibliothèque standard) : [references.md](../references.md).

## 0. Préparation

1. Installez les paquets de la section « Prérequis » de
   [scripts/README.md](../scripts/README.md) (déjà fait sur les PC de l'école).
2. Dans **chaque** terminal, choisissez la carte : `export BOARD=de10-standard`
3. Téléchargez le bitstream sur Moodle, et installez-le :
   `scripts/add-rbf.sh ~/Téléchargements/ControlPanel-DE10-Standard.rbf`
4. Carte éteinte, placez les interrupteurs SW10 (MSEL) 1 à 5 sur **ON OFF ON OFF ON**.

## 1. U-Boot

```bash
BINOME=xxx scripts/build-uboot.sh     # votre numéro, donné par l'enseignant
```

Ce numéro fixe l'adresse MAC de votre carte : **deux binômes ne doivent pas avoir le même**.

- **Q1.** Que contient `u-boot-with-spl.sfp` ? Quel est le rôle du SPL ?
- **Q2.** Pourquoi faut-il un compilateur `arm-linux-gnueabihf-` ?
- **Q3.** Que fait `PREBOOT` dans [config/u-boot/10-tp.config](../config/u-boot/10-tp.config) ?
  Pourquoi les commandes sont-elles reliées par `&&` et non par `;` ?

## 2. Noyau

Lancez-le dans un second terminal, pendant la compilation d'U-Boot.

```bash
scripts/build-kernel.sh
```

- **Q4.** Qu'est-ce qu'un *defconfig* ? Que font les fichiers de `config/linux/` ?
- **Q5.** À quoi sert un *device tree* ? Comparez `socfpga_cyclone5_de10standard.dts` et
  `socfpga_cyclone5_de10standard_controlpanel.dts` (dossier
  `emb/linux-socfpga/arch/arm/boot/dts/intel/socfpga/`) : que décrit le second en plus ?

## 3. Système de fichiers racine

```bash
DE10_HOSTNAME=de10-xx scripts/build-rootfs.sh     # xx : votre numéro de binôme
```

- **Q6.** Pourquoi `debootstrap` travaille-t-il en deux étapes ? Quel est le rôle de qemu ?
- **Q7.** Où sont placés les modules du noyau, et pourquoi doivent-ils correspondre
  exactement au `zImage` ?

## 4. Carte SD et premier démarrage

On démarre d'abord avec le device tree du noyau `linux-socfpga`, **sans programmer le FPGA**
(`FPGA=` vide).

> **Attention** : la carte SD est entièrement effacée. Vérifiez son nom avec `lsblk`, avant
> et après l'avoir insérée.

```bash
lsblk
FPGA= scripts/build-sdcard.sh /dev/sdX
minicom -D /dev/ttyUSB0                  # port série USB de la carte
```

- **Q8.** Quelles sont les trois partitions, et que contient chacune ? Comment la ROM du SoC
  trouve-t-elle U-Boot ?
- **Q9.** Retrouvez dans la console : le SPL, U-Boot, le noyau, puis `systemd`. Quel DTB a été
  chargé ?
- Relevez l'adresse MAC et l'adresse IP (`ip addr`). La MAC est-elle celle de votre binôme ?
- **Q9 bis.** Que se passerait-il si deux cartes du réseau avaient la même adresse MAC ?
- Connectez-vous depuis le PC : `ssh root@<ip>`.

## 5. Programmer le FPGA : ControlPanel

Il n'est pas nécessaire de refaire la carte.
Depuis le PC :

```bash
scp fpga/ControlPanel-DE10-Standard/soc_system.rbf root@<ip>:
```

Puis sur la carte :

```bash
mount /dev/mmcblk0p1 /mnt
cp soc_system.rbf /mnt/
vi /mnt/extlinux/extlinux.conf      # ligne FDT : socfpga_cyclone5_de10standard_controlpanel.dtb
umount /mnt
reboot
```

U-Boot doit afficher `--- FPGA ready ---`. Le logo de Linux, puis une invite de connexion,
s'affichent sur le **LCD**.

- **Q10.** Pourquoi ne faut-il pas utiliser ce DTB si le FPGA n'est pas programmé ?
- Allumez LED1 depuis Linux :
  `echo 1 > /sys/class/leds/fpga_led1/brightness`
- Lisez l'identifiant du design :
  `cat /sys/bus/platform/devices/ff201000.sysid/sysid/id`. Quelle est la valeur attendue ?

## 6. Programme client : dessiner sur le LCD

Le FPGA lit une image dans la mémoire du processeur et l'envoie au LCD. Le pilote `altvipfb` donne
accès à cette image par `/dev/fb0` : 800×480 pixels de 4 octets (bleu, vert, rouge, inutilisé).

```bash
dmesg | grep altvipfb
head -c 1536000 /dev/urandom > /dev/fb0      # bruit coloré
head -c 1536000 /dev/zero > /dev/fb0         # écran noir
```

- **Q11.** D'où vient le nombre 1536000 ? Quel nœud du device tree donne au pilote la taille de
  l'écran ?

Le programme client est à écrire **en Rust**. Complétez [main.rs](client_fb_rust/src/main.rs) ; les
structures de `<linux/fb.h>` sont fournies dans [fb.rs](client_fb_rust/src/fb.rs). Il se compile
**sur le PC** :

```bash
rustup target add armv7-unknown-linux-gnueabihf      # une seule fois
source env.sh
make -C tp1/client_fb_rust
scp tp1/client_fb_rust/fb_client root@<ip>:
```

1. Complétez `Screen::open` et `drop`, puis `set`, `fill_rect` et `draw_bars`. Sur la carte :
   `./fb_client`.
2. **Facultatif** : complétez `animate`. Sur la carte : `./fb_client anim`.

Pour comparer (facultatif), le même programme est à compléter en C dans
[fb_client.c](client_fb/fb_client.c) (`make -C tp1/client_fb`).

La console texte dessine aussi dans cette image. Pour l'arrêter :
`echo 0 > /sys/class/vtconsole/vtcon1/bind` (1 pour la remettre).

- **Q12.** Que fait `mmap` ? Pourquoi n'y a-t-il plus besoin de `write` pour modifier l'image ?
- **Q12 bis.** Quels appels demandent `unsafe` ? Que doit vérifier `Screen::open` pour que `set` soit
  sûre ? Que se passerait-il en C avec un pixel en dehors de l'écran ?
- **Q13.** Pourquoi utiliser `line_length` plutôt que `width * 4` ?
- **Q14** (facultatif, avec `animate`). Le carré est-il toujours dessiné proprement ? D'où
  vient le défaut ? (On le corrigera au TP2.)

- **Q14 bis** (facultatif). Réécrivez la projection avec la bibliothèque `memmap2`
  (`MmapOptions::len` et `map_raw`, après `cargo add memmap2` dans `tp1/client_fb_rust/`). Quels blocs
  `unsafe` disparaissent, lesquels restent, et pourquoi ? Pourquoi `map_raw` plutôt que `map_mut` ?

## 7. Premier module en Rust

Le module [hello_rust](hello_rust/hello_rust.rs) se compile aussi sur le PC :

```bash
make -C tp1/hello_rust
scp tp1/hello_rust/hello_rust.ko root@<ip>:
```

Sur la carte :

```bash
insmod hello_rust.ko; dmesg | tail -1
lsmod
rmmod hello_rust; dmesg | tail -1
```

- **Q15.** Quelle fonction est appelée par `insmod` ? Et par `rmmod` ?
- **Q16.** Que donne `modinfo hello_rust.ko` ? Comparez `vermagic` avec `uname -r`.

## 8. Premier pilote en Rust : les LED

Le PIO des LED est à l'adresse `0xff203000`. Son registre `DATA` (offset 0) contient un bit par
LED. Complétez le pilote [leds](leds/leds.rs) aux endroits marqués `TODO`. Incomplet, il compile,
parfois avec des avertissements ; ses fonctions renvoient `ENOTSUPP`.

- **Q17.** Dans `probe`, que fait `iomap_sized` ? À quel champ du device tree correspond
  `io_request_by_index(0)` ?

Complétez `show`, puis `unbind`. Compilez avec `make -C tp1/leds`, puis copiez `leds.ko` sur la carte.

Linux utilise déjà ce PIO. Sur la carte, détachez ses pilotes, puis chargez le vôtre :

```bash
echo fpga-leds > /sys/bus/platform/drivers/leds-gpio/unbind
echo ff203000.gpio > /sys/bus/platform/drivers/altera_gpio/unbind
insmod leds.ko motif=0x2aa; dmesg | tail -1
rmmod leds
```

- **Q18.** Que se passe-t-il si l'on ne détache pas `altera_gpio` ? Pourquoi ?
- **Q19.** Le Nios II du FPGA est relié au même PIO. Quel problème cela peut-il poser ?

Pour revenir à l'état initial :

```bash
echo ff203000.gpio > /sys/bus/platform/drivers/altera_gpio/bind
echo fpga-leds > /sys/bus/platform/drivers/leds-gpio/bind
```

## Pour aller plus loin

Ajoutez à `hello_rust` un paramètre `nombre` : le module affiche « Bonjour » autant de fois.
Inspirez-vous de `leds`.
