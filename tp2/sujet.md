# TP2 : modules Rust pour le FPGA

Quatre modules, du plus simple au plus complet, sur le design **ControlPanel** de la DE10-Nano :

| Étape | Module | But |
|---|---|---|
| [1](1_leds/leds.rs) | `leds` | Écrire un motif sur les LED |
| [2](2_hdmi/vfr_hdmi.rs) | `vfr_hdmi` | Afficher une image fixe en HDMI |
| [3](3_dev/vfr_dev.rs) | `vfr_dev` | Modifier l'image par `/dev/vfr` |
| [4](4_flip/vfr_flip.rs) | `vfr_flip` | Double tampon, sans déchirement |

Le code est à compléter aux endroits marqués `TODO`. Un module incomplet compile, parfois avec
des avertissements sur ce qui n'est pas encore utilisé ; ses fonctions renvoient `ENOTSUPP`.

## 0. Préparation

- La carte démarre comme à la fin du TP1 : rbf ControlPanel, DTB `..._controlpanel.dtb`.
- Un écran HDMI est branché **avant** la mise sous tension.
- Pour chaque étape :

```bash
source env.sh                           # une fois par terminal
make -C tp2/1_leds
scp tp2/1_leds/leds.ko root@<ip>:
```

## 1. LED

Le PIO des LED est à l'adresse `0xff203000`. Son registre `DATA` (offset 0) contient un bit par
LED.

1. Dans `probe`, que fait `iomap_sized` ? À quel champ du device tree correspond
   `io_request_by_index(0)` ?
2. Complétez `show`, puis `unbind`.
3. Linux utilise déjà ce PIO. Détachez ses pilotes, puis chargez le vôtre :

```bash
echo leds > /sys/bus/platform/drivers/leds-gpio/unbind
echo ff203000.gpio > /sys/bus/platform/drivers/altera_gpio/unbind
insmod leds.ko motif=0xaa; dmesg | tail -1
rmmod leds
```

4. Que se passe-t-il si l'on ne détache pas `altera_gpio` ? Pourquoi ?
5. Pourquoi LED0 clignote-t-elle toujours ?

Pour revenir à l'état initial :

```bash
echo ff203000.gpio > /sys/bus/platform/drivers/altera_gpio/bind
echo leds > /sys/bus/platform/drivers/leds-gpio/bind
```

## 2. Image fixe en HDMI

Le **Frame Reader** (`0xff231000`) lit une image en DDR et l'envoie à la sortie HDMI :
1024×768 à 60 Hz, 4 octets par pixel (`x8r8g8b8`). Il possède deux **banques**, c'est-à-dire
deux descriptions d'image ; on n'utilise ici que la banque 0.

| Offset | Registre | Contenu |
|---|---|---|
| `0x00` | CONTROL | bit 0 : GO ; bit 1 : mémoriser les fins d'image |
| `0x04` | STATUS | bit 0 : lecture en cours |
| `0x08` | INTERRUPT | bit 1 : fin d'image (écrire 1 pour effacer) |
| `0x0c` | FRAME_SELECT | banque à afficher, prise en compte entre deux images |
| `0x10` | banque 0 | voir ci-dessous |
| `0x2c` | banque 1 | voir ci-dessous |

| Offset dans la banque | Registre | Contenu |
|---|---|---|
| `+0x00` | BASE | adresse physique de l'image |
| `+0x04` | WORDS | nombre de mots de 128 bits |
| `+0x08` | SAMPLES | nombre de pixels |
| `+0x10` | WIDTH | largeur |
| `+0x14` | HEIGHT | hauteur |
| `+0x18` | INTERLACED | 3 : progressif |

1. Quelle est la taille d'une image ? Pourquoi l'allouer avec `Coherent` plutôt qu'avec `KVec` ?
2. Complétez `start`, `draw_bars`, puis `stop`.
3. Pourquoi `stop` doit-elle attendre avant que l'image soit libérée ?
4. Chargez le module : huit barres de couleur s'affichent. Déchargez-le.

## 3. Image modifiable : `/dev/vfr`

Le fichier `/dev/vfr` contient l'image : on peut la lire, l'écrire et s'y déplacer. Le code
d'enregistrement du périphérique est fourni.

1. Pourquoi l'image est-elle dans un `Arc` ? Que se passerait-il si le pilote était retiré
   pendant qu'un programme a le fichier ouvert ?
2. Reprenez `start` et `stop`, puis complétez `range`, `write_iter` et `read_iter`.
3. Testez. Un seul module `vfr_*` peut être chargé à la fois :

```bash
rmmod vfr_hdmi; insmod vfr_dev.ko
head -c 3145728 /dev/urandom > /dev/vfr
head -c 1572864 /dev/zero > /dev/vfr          # moitié haute en noir
cp /dev/vfr image.raw                         # relecture
ls -l image.raw                               # 3145728 octets
```

4. Affichez une photo. Sur le PC :

```bash
ffmpeg -i photo.jpg -vf scale=1024:768 -pix_fmt bgr0 -f rawvideo photo.raw
scp photo.raw root@<ip>:
```

puis, sur la carte, `cat photo.raw > /dev/vfr`.

5. Compilez sur la carte le programme [anim.c](4_flip/anim.c) (`gcc -O2 -o anim anim.c`) et
   lancez-le. Quel défaut voyez-vous ? D'où vient-il ?

## 4. Double tampon

Pendant que le FPGA affiche une banque, le programme remplit l'autre ; quand elle est complète,
on échange.

1. Reprenez les fonctions des étapes précédentes, en programmant les deux banques.
2. Complétez `flip`. L'interruption du Frame Reader n'est pas reliée au processeur dans
   ControlPanel : il faut surveiller le registre INTERRUPT.
3. Complétez `write_iter` : écrire le dernier octet d'une image l'affiche.
4. Pourquoi faut-il attendre la fin de l'image en cours avant de rendre la main ? Que se
   passerait-il si l'on effaçait INTERRUPT avant d'écrire FRAME_SELECT ?
5. Testez :

```bash
rmmod vfr_dev; insmod vfr_flip.ko
time sh -c 'head -c 377487360 /dev/zero > /dev/vfr'    # 120 images
./anim
```

Combien de temps prennent au minimum 120 images ? La barre est-elle encore coupée ?
