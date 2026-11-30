# TP1 : système Linux et premier module en Rust

À la fin de ce TP, votre carte démarre un Linux que vous avez compilé, le FPGA est programmé
au démarrage, et vous avez chargé votre premier module noyau en Rust.

Les étapes du TP sont automatisées par les scripts de `scripts/`. **Lisez chaque script avant
de le lancer** : les questions portent sur ce qu'il fait. Profitez des compilations pour y
répondre.

Repérez votre carte, puis utilisez ses valeurs dans tout le sujet :

| | DE10-Nano | DE10-Standard + VEEK-MT2S |
|---|---|---|
| `BOARD` | `de10-nano` | `de10-standard` |
| Bitstream (Moodle) | `ControlPanel-DE10-Nano.rbf` | `ControlPanel-DE10-Standard.rbf` |
| Dossier du bitstream | `fpga/ControlPanel` | `fpga/ControlPanel-DE10-Standard` |
| DTB du noyau seul | `socfpga_cyclone5_de10nano.dtb` | `socfpga_cyclone5_de10standard.dtb` |
| DTB ControlPanel | `socfpga_cyclone5_de10nano_controlpanel.dtb` | `socfpga_cyclone5_de10standard_controlpanel.dtb` |

Dans chaque terminal : `export BOARD=de10-nano` (ou `de10-standard`). Ne mélangez pas les
fichiers des deux cartes.

## 0. Préparation

1. Installez les paquets de la section « Prérequis » de
   [scripts/README.md](../scripts/README.md) (déjà fait sur les PC de l'école).
2. Téléchargez sur Moodle le bitstream de votre carte, et installez-le :
   `scripts/add-rbf.sh ~/Téléchargements/ControlPanel-DE10-Nano.rbf`
3. Carte éteinte, placez les interrupteurs SW10 (MSEL) 1 à 5 sur **ON OFF ON OFF ON**.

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

```bash
scripts/build-kernel.sh
```

- **Q4.** Qu'est-ce qu'un *defconfig* ? Que font les fichiers de `config/linux/` ?
- **Q5.** À quoi sert un *device tree* ? Comparez
  les deux sources `.dts` de votre carte (dossier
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
minicom -D /dev/ttyUSB0                  # port série USB de la carte (J4 sur la DE10-Nano)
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
scp fpga/ControlPanel/soc_system.rbf root@<ip>:    # dossier de votre carte
```

Puis sur la carte :

```bash
mount /dev/mmcblk0p1 /mnt
cp soc_system.rbf /mnt/
vi /mnt/extlinux/extlinux.conf      # remplacer le DTB de la ligne FDT par
                                    # le DTB ControlPanel de votre carte
umount /mnt
reboot
```

U-Boot doit afficher `--- FPGA ready ---`. Sur la DE10-Nano, **LED0 clignote**.
Sur la DE10-Standard, le logo de Linux, puis une invite de connexion, s'affichent sur le **LCD**.

- **Q10.** (DE10-Nano) LED0 clignote-t-elle grâce à Linux ou grâce au FPGA ? Comment le vérifier ?
- **Q11.** Pourquoi ne faut-il pas utiliser ce DTB si le FPGA n'est pas programmé ?
- Allumez LED1 depuis Linux :
  `echo 1 > /sys/class/leds/fpga_led1/brightness`
- Lisez l'identifiant du design :
  `cat /sys/bus/platform/devices/ff201000.sysid/sysid/id`. Quelle est la valeur attendue ?

### Le LCD (DE10-Standard + VEEK-MT2S seulement)

Le FPGA lit une image en mémoire et l'envoie au LCD. Linux donne accès à cette image par
`/dev/fb0` : 800×480 pixels de 4 octets (bleu, vert, rouge, inutilisé).

```bash
dmesg | grep altvipfb
head -c 1536000 /dev/urandom > /dev/fb0                          # bruit coloré
head -c 1536000 /dev/zero > /dev/fb0                             # écran noir
head -c 768000 /dev/zero | tr '\0' '\377' > /dev/fb0             # moitié haute blanche
```

- **Q11 bis.** D'où vient le nombre 1536000 ? Que se passe-t-il si l'on écrit davantage ?
- **Q11 ter.** Quel nœud du device tree décrit cet affichage ? À quoi servent ses propriétés
  `max-width` et `max-height` ? Retrouvez dans `patches/linux/` le pilote qui les lit.

## 6. Premier module en Rust

Le module [hello_rust](hello_rust/hello_rust.rs) se compile **sur le PC** :

```bash
source env.sh
make -C tp1/hello_rust
scp tp1/hello_rust/hello_rust.ko root@<ip>:
```

Sur la carte :

```bash
insmod hello_rust.ko; dmesg | tail -1
lsmod
rmmod hello_rust; dmesg | tail -1
```

- **Q12.** Quelle fonction est appelée par `insmod` ? Et par `rmmod` ?
- **Q13.** Que donne `modinfo hello_rust.ko` ? Comparez `vermagic` avec `uname -r`.
- **Q14.** Ajoutez un paramètre `nombre` : le module affiche « Bonjour » autant de fois.
  Inspirez-vous de `emb/linux-socfpga/samples/rust/rust_minimal.rs`.
