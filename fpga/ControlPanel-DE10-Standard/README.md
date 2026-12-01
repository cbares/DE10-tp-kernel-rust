# ControlPanel (DE10-Standard + VEEK-MT2S) : soc_system.rbf

Bitstream du design de démonstration **ControlPanel** de Terasic pour la DE10-Standard équipée
de la carte fille **VEEK-MT2S**, recopié tel quel.

| | |
|---|---|
| Origine | CD Terasic de la carte, projet ControlPanel (chemin et `.sof` non relevés) |
| Fichiers reçus | `soc_system.rbf`, `soc_system.dts` et `soc_system.qsys` du 06/06/2017 |
| dts | `quartus-soc_system.dts` : généré par sopc2dts 16.1 le 02/05/2017, référence non compilée |
| Qsys | `quartus-soc_system.qsys` (Quartus 16.1) : référence, plus complet que le dts |
| SW10 | ON OFF ON OFF ON (MSEL `01010`, readme de l'image Terasic `VEEK_MT2S_LXDE`) |
| FPGA | Cyclone V `5CSXFC6D6F31C6` (DE10-Standard uniquement) |
| DTB associé | `socfpga_cyclone5_de10standard_controlpanel.dtb` (`design.conf`, `patches/linux/0004-*` à `0007-*`) |

Empreinte SHA-256 (`sha256sum -c SHA256SUMS`) :

```
2023f045d2b0e0f12d30693bf69e2e74f6c96b078c0e70aa335ed54675b1c375  soc_system.rbf
```

Sysid attendu : `id` 2899645186 (comme sur la DE10-Nano), `timestamp` 1496460868.

| IP (pont lightweight) | Adresse |
|---|---|
| sysid | `0xff201000` |
| LEDR (10) | `0xff203000` |
| SW (10) | `0xff204000` |
| KEY (4) | `0xff205000` |
| Frame Reader VIP, 800x480 (pilote `altvipfb`, `/dev/fb0`) | `0xff231000` |
| SPI | `0xff235000` |
| I2C tactile FT5406, PIO ts_interrupt (front descendant, IRQ 44) | `0xff250000`, `0xff251000` |
| I2C caméra, PIO camera_pwdn_n | `0xff252000`, `0xff253000` |
| I2C MIPI, PIO mipi_reset_n | `0xff254000`, `0xff255000` |
| SPI centrale inertielle, PIO mpu_int | `0xff256000`, `0xff257000` |
| I2C capteur de lumière, PIO light_int | `0xff258000`, `0xff259000` |

Les fichiers `quartus-*` ne sont pas distribués aux étudiants.

Présents dans le `.qsys` mais non décrits dans le DTB : audio (`0xff200000`), ILC (`0xff200400`),
JTAG UART (`0xff202000`), mixeur VIP (`0xff232000`), afficheur 7 segments (`0xff233000`), infrarouge
(`0xff234000`), entrée vidéo (`0xff236000` à `0xff23b000`).

**Trajet de l'image** : DDR3 du HPS → `f2h_axi_slave` (pont FPGA→HPS, pas le port
`f2h_sdram0`) → Frame Reader → mixeur VIP → LCD. Linux ne règle que le Frame Reader, par le pont
lightweight ; `bridge enable` dans U-Boot active aussi le pont FPGA→HPS, indispensable à l'image.

Un **Nios II**, qui démarre avec le FPGA, configure les IP vidéo au démarrage (manuel Terasic
« VEEK-MT2S Control Panel », 1.1). Il est relié au mixeur, mais pas au Frame Reader.
Il accède aussi aux LED, au JTAG UART, à la caméra et à ses deux bus I2C.
Ces deux bus sont désactivés dans le DTB, pour que Linux ne s'en serve pas en même temps.
