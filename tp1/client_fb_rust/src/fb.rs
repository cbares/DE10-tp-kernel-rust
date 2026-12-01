//! Interface de /dev/fb0 : structures et requêtes de <linux/fb.h> (fourni).
#![allow(dead_code)]

use std::ffi::{c_char, c_ulong};

pub const FBIOGET_VSCREENINFO: c_ulong = 0x4600;
pub const FBIOGET_FSCREENINFO: c_ulong = 0x4602;

/// `struct fb_var_screeninfo`, dont seul le début est détaillé.
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct VarScreenInfo {
    pub xres: u32,
    pub yres: u32,
    pub xres_virtual: u32,
    pub yres_virtual: u32,
    pub xoffset: u32,
    pub yoffset: u32,
    pub bits_per_pixel: u32,
    pub grayscale: u32,
    _rest: [u32; 32],
}

/// `struct fb_fix_screeninfo`.
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct FixScreenInfo {
    id: [c_char; 16],
    smem_start: c_ulong,
    /// Octets de l'image.
    pub smem_len: u32,
    kind: u32,
    type_aux: u32,
    visual: u32,
    xpanstep: u16,
    ypanstep: u16,
    ywrapstep: u16,
    /// Octets d'une ligne.
    pub line_length: u32,
    mmio_start: c_ulong,
    mmio_len: u32,
    accel: u32,
    capabilities: u16,
    reserved: [u16; 2],
}

// Le noyau écrit toute la structure : une taille fausse corromprait la mémoire.
const _: () = assert!(size_of::<VarScreenInfo>() == 160);
#[cfg(target_pointer_width = "32")]
const _: () = assert!(size_of::<FixScreenInfo>() == 68);
