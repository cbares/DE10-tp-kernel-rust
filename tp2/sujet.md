# TP2 : modules Rust pour l'affichage

Cartes : **DE10-Standard + VEEK-MT2S** (LCD) ou **DE10-Nano** (écran HDMI), avec le design
**ControlPanel**. Durée : 4 h.

| | DE10-Standard + VEEK-MT2S | DE10-Nano |
|---|---|---|
| `BOARD` | `de10-standard` | `de10-nano` |
| Écran | LCD, 800×480 | HDMI, 1024×768 |
| Taille d'une image | 1536000 octets | 3145728 octets |
| `compatible` du Frame Reader | `altr,vip-frame-reader-14.0` | `altr,vip-frame-reader-9.1` |

Le même code fonctionne sur les deux cartes : les modules lisent la taille de l'écran dans le
device tree.

| Étape | À écrire | But |
|---|---|---|
| [1](1_hdmi/vfr_hdmi.rs) | module `vfr_hdmi` | Afficher une image fixe |
| [2](2_dev/vfr_dev.rs) | module `vfr_dev` et [client](client_rust/src/bin/vfr_client.rs) | Modifier l'image par `/dev/vfr` |
| [3](3_flip/vfr_flip.rs), **notée en plus** | module `vfr_flip` | Double tampon, sans déchirement |
| [4](4_key/key.rs), **bonus** | module `key` et [client](client_rust/src/bin/key_client.rs) | Interruptions des boutons |

Les étapes 1 et 2 sont obligatoires. Le code est à compléter aux endroits marqués `TODO`. Un module
incomplet compile, parfois avec des avertissements sur ce qui n'est pas encore utilisé ; ses
fonctions renvoient `ENOTSUPP`.

Documentation Rust (noyau, `libc`, bibliothèque standard) : [references.md](../references.md).

## 0. Préparation

Faites **seulement** la partie qui concerne votre carte.

### DE10-Standard

Gardez la carte SD du TP1. Au TP1, le pilote `altvipfb` du noyau utilisait le Frame Reader : il faut
l'empêcher de démarrer, pour laisser la place à vos modules. Sur la carte :

```bash
mount /dev/mmcblk0p1 /mnt
sed -i '/APPEND/ s/$/ initcall_blacklist=altvipfb_driver_init/' /mnt/extlinux/extlinux.conf
cat /mnt/extlinux/extlinux.conf         # l'option doit y être une seule fois
umount /mnt
reboot
```

La console texte n'apparaît plus sur le LCD, et `/dev/fb0` n'existe plus. C'est voulu.

### DE10-Nano

Le noyau et le système de fichiers du TP1 conviennent, mais il faut un autre U-Boot et une carte SD
pour la DE10-Nano. Le dossier `emb/` du TP1 doit être présent :

```bash
export BOARD=de10-nano                  # dans chaque terminal
scripts/add-rbf.sh ~/Téléchargements/ControlPanel-DE10-Nano.rbf      # fichier de Moodle
BINOME=xxx scripts/build-uboot.sh       # votre numéro
lsblk
scripts/build-sdcard.sh /dev/sdX        # la carte SD est entièrement effacée
```

- Pourquoi ne peut-on pas garder l'U-Boot de la DE10-Standard ?
- Carte éteinte, placez les interrupteurs SW10 (MSEL) 1 à 5 sur **ON OFF ON OFF ON**.
- Branchez un écran HDMI **avant** la mise sous tension.
- U-Boot doit afficher `--- FPGA ready ---`, et LED0 clignoter.

### Pour chaque étape

Sur le PC :

```bash
source env.sh                           # une fois par terminal
make -C tp2/1_hdmi
scp tp2/1_hdmi/vfr_hdmi.ko root@<ip>:
```

## 1. Image fixe

Le **Frame Reader** (`0xff231000`) lit une image en DDR et l'envoie à l'écran, à 60 Hz
environ, 4 octets par pixel (`x8r8g8b8`). Il possède deux **banques**, c'est-à-dire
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

1. Quelle est la taille d'une image ? Où `Size::read` la trouve-t-elle ? Pourquoi l'allouer avec `Coherent` plutôt qu'avec `KVec` ?
2. Complétez `start`, `draw_bars`, puis `stop`.
3. Pourquoi `stop` doit-elle attendre avant que l'image soit libérée ?
4. Chargez le module : huit barres de couleur s'affichent. Déchargez-le.
5. Pourquoi la table `OF_TABLE` contient-elle deux noms ? Que se passe-t-il, sur la DE10-Standard, si
   `altvipfb` a démarré avant votre module ?

## 2. Image modifiable : `/dev/vfr`

Le fichier `/dev/vfr` contient l'image : on peut la lire, l'écrire et s'y déplacer. Le code
d'enregistrement du périphérique est fourni.

1. Pourquoi l'image est-elle dans un `Arc` ? Que se passerait-il si le pilote était retiré
   pendant qu'un programme a le fichier ouvert ?
2. Reprenez `start` et `stop`, puis complétez `range`, `write_iter` et `read_iter`.
3. Testez. Un seul module `vfr_*` peut être chargé à la fois :

```bash
rmmod vfr_hdmi; insmod vfr_dev.ko
TAILLE=1536000                                # 3145728 sur la DE10-Nano
head -c $TAILLE /dev/urandom > /dev/vfr
head -c $((TAILLE / 2)) /dev/zero > /dev/vfr  # moitié haute en noir
cp /dev/vfr image.raw                         # relecture
ls -l image.raw                               # la taille de l'image
```

4. Affichez une photo. Sur le PC (800:480, ou 1024:768 sur la DE10-Nano) :

```bash
ffmpeg -i photo.jpg -vf scale=800:480 -pix_fmt bgr0 -f rawvideo photo.raw
scp photo.raw root@<ip>:
```

puis, sur la carte, `cat photo.raw > /dev/vfr`.

5. Écrivez le programme client **en Rust** : complétez `fill` et `write_frame` dans
   [lib.rs](client_rust/src/lib.rs), puis `draw_gradient` et `draw_bar` dans
   [vfr_client.rs](client_rust/src/bin/vfr_client.rs). Sur le PC :

```bash
rustup target add armv7-unknown-linux-gnueabihf      # une seule fois
make -C tp2/client_rust
scp tp2/client_rust/vfr_client root@<ip>:
```

   Sur la carte, lancez `./vfr_client`, puis `./vfr_client anim`. Quel défaut voyez-vous pendant
   l'animation ? D'où vient-il ?
6. Que fait `write_all` de plus que `write` ? Pourquoi ce client n'a-t-il pas besoin d'`unsafe`, à la
   différence de celui du TP1 ? Au TP1, le client
   utilisait `mmap` : que faudrait-il ajouter au module pour faire de même ?

Pour comparer (facultatif), les clients sont aussi à compléter en C dans `client/`
(`make -C tp2/client`).

## 3. Double tampon (notée en plus)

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
time head -c $((120 * TAILLE)) /dev/zero > /dev/vfr    # 120 images
./vfr_client anim
```

Combien de temps prennent au minimum 120 images ? La barre est-elle encore coupée ?
Combien d'images par seconde mesure votre client ? Pourquoi ne peut-il pas dépasser 60 ?

## 4. Boutons et interruptions (bonus)

Jusqu'ici, le module surveillait un registre. Ici, c'est le matériel qui prévient : chaque appui
déclenche une interruption. `/dev/key` fait attendre le programme jusqu'à l'appui.

1. Dans le device tree de votre carte, retrouvez le nœud `tp-keys`. Que signifie
   `interrupts-extended` ? Quel pilote gère les registres du PIO ?
2. Complétez `handle_threaded`, `wait` et `read_iter` dans [key.rs](4_key/key.rs).
3. Testez. Sur la DE10-Standard, le relâchement compte aussi : le PIO y est construit pour détecter
   les deux fronts.

```bash
insmod key.ko
cat /dev/key                         # appuyez sur KEY0 et KEY1, Ctrl-C pour finir
grep -E 'key[01]' /proc/interrupts   # nombre d'interruptions
```

4. Pourquoi le gestionnaire d'interruption est-il un *thread* ? Qu'est-ce qui serait interdit sinon ?
5. Pourquoi `wait_interruptible` reçoit-elle le verrou ? Que se passerait-il si un appui arrivait
   entre le test du compteur et la mise en sommeil ?
6. Complétez [key_client.rs](client_rust/src/bin/key_client.rs) : chaque appui change la couleur de l'écran. Il
   utilise `vfr_dev` ou `vfr_flip`.
7. Quelle part du processeur le client utilise-t-il pendant l'attente (`top`) ?
