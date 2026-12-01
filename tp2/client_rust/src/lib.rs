//! Image de l'écran et accès à /dev/vfr, communs aux deux programmes.

use std::{
    fs::{self, File, OpenOptions},
    io::{self, Seek, Write},
};

/// Lit une propriété entière du Frame Reader dans le device tree (grand-boutiste).
fn read_dt(name: &str) -> io::Result<usize> {
    let path = format!("/sys/bus/platform/devices/ff231000.display/of_node/{name}");
    let bytes = fs::read(&path)?;
    let bytes: [u8; 4] = bytes
        .try_into()
        .map_err(|_| io::Error::other(format!("{path} : 4 octets attendus")))?;
    Ok(u32::from_be_bytes(bytes) as usize)
}

/// Une image en mémoire, pas encore affichée.
pub struct Image {
    pub width: usize,
    pub height: usize,
    /// 4 octets par pixel (bleu, vert, rouge, inutilisé), ligne par ligne.
    data: Vec<u8>,
}

impl Image {
    /// Une image noire de la taille de l'écran : 1024x768 (HDMI) ou 800x480 (LCD).
    pub fn new() -> io::Result<Self> {
        let width = read_dt("max-width")?;
        let height = read_dt("max-height")?;
        Ok(Self { width, height, data: vec![0; width * height * 4] })
    }

    /// Dessine toute l'image : `color(x, y)` donne la couleur 0xRRGGBB d'un pixel.
    pub fn fill(&mut self, color: impl Fn(usize, usize) -> u32) {
        // TODO : parcourir les lignes (data.chunks_exact_mut(width * 4)), puis les pixels d'une ligne
        // (chunks_exact_mut(4)). to_le_bytes donne les octets d'une couleur, dans l'ordre de la mémoire.
        let _ = (color(0, 0), &mut self.data);
    }
}

/// /dev/vfr, ouvert en écriture.
pub struct Vfr(File);

impl Vfr {
    pub fn open() -> io::Result<Self> {
        Ok(Self(OpenOptions::new().write(true).open("/dev/vfr")?))
    }

    /// Envoie l'image complète au pilote.
    pub fn write_frame(&mut self, image: &Image) -> io::Result<()> {
        // TODO : revenir au début de /dev/vfr (rewind), puis écrire toute l'image.
        let _ = (Seek::rewind(&mut self.0), Write::flush(&mut self.0), image);
        Err(io::Error::other("write_frame : à compléter"))
    }
}
