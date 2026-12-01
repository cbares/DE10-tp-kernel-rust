# ControlPanel : soc_system.rbf

Bitstream du design de démonstration **ControlPanel** de Terasic, recopié tel quel.

| | |
|---|---|
| Origine | CD Terasic `DE10-Nano_V.1.1.0_CD`, `Demonstrations/SoC_FPGA/ControlPanel/Quartus/output_files/soc_system.rbf` |
| Source | `DE10_NANO_SOC_FB.sof` (23/03/2017), Quartus 16.0.2 |
| Conversion | `quartus_cpf -c -o bitstream_compression=on DE10_NANO_SOC_FB.sof soc_system.rbf` (rbf compressé) |
| SW10 | **ON OFF ON OFF ON** (MSEL `01010`, FPPx32 avec compression) |
| FPGA | Cyclone V `5CSEBA6U23I7` (DE10-Nano uniquement) |
| DTB associé | `socfpga_cyclone5_de10nano_controlpanel.dtb` (`design.conf`, `patches/linux/0002-*`, `0007-*` et `0008-*`) |

Le rbf étant compressé, il ne se charge pas avec le réglage du TP1 (SW10 tout sur ON,
MSEL `00000`) : U-Boot affiche alors `Command 'load' failed: Error -6`. Une fois chargé,
`LED[0]` clignote. Détails dans le README à la racine, « Réglage de SW10 (MSEL) ».

Empreintes SHA-256 :

```
ae5b880c4c0a163c814d2f925165383a1aa5fe66d3f4aa6dc943017d5751117e  soc_system.rbf
7842d6d9be01c1e914b5509909926a4d86b610159796232dc57e29ffc07ca523  DE10_NANO_SOC_FB.sof (sur le CD)
```

Vérifier la copie : `sha256sum -c SHA256SUMS`.

IP sur le pont lightweight (`0xff200000`) : sysid, JTAG UART, PIO LEDs (8), PIO
interrupteurs (4), PIO boutons (2), Interrupt Latency Counter, Frame Reader VIP (HDMI).
