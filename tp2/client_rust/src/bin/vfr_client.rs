//! Programme client de /dev/vfr (sortie HDMI ou LCD, modules vfr_dev et vfr_flip).
//!
//!   vfr_client          affiche un dégradé
//!   vfr_client anim     fait défiler une barre, 600 images, et mesure la cadence

use std::{io, time::Instant};
use tp2_client::{Image, Vfr};

/// Dégradé : le rouge croît avec x, le vert avec y.
fn draw_gradient(image: &mut Image) {
    let (width, height) = (image.width, image.height);
    // TODO : le rouge va de 0 à 255 sur la largeur, le vert de 0 à 255 sur la hauteur.
    let _ = (width, height);
    image.fill(|_x, _y| 0xffffff);
}

/// Barre blanche verticale, large de 64 pixels, à la position x0 (modulo la largeur).
fn draw_bar(image: &mut Image, x0: usize) {
    // TODO : fond 0x000040.
    let _ = (image, x0);
}

fn main() -> io::Result<()> {
    let mut vfr = Vfr::open()?;
    let mut image = Image::new()?;

    match std::env::args().nth(1).as_deref() {
        Some("anim") => {
            let start = Instant::now();
            for n in 0..600 {
                draw_bar(&mut image, n * 8);
                vfr.write_frame(&image)?;
            }
            println!("{:.1} images par seconde", 600.0 / start.elapsed().as_secs_f64());
        }
        _ => {
            draw_gradient(&mut image);
            vfr.write_frame(&image)?;
        }
    }
    Ok(())
}
