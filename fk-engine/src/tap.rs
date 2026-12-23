//! Which key did a touch mean? The single implementation used by the app and the benchmark.

use crate::model::{OTHER, SYMBOLS};

/// Inside this share of a key's width and height, the key always wins.
/// It is also the smallest a key can effectively shrink to.
pub const CORE: f32 = 0.70;
/// The largest a key can effectively grow to.
pub const REACH: f32 = 1.35;
/// Touch noise, as a share of the key's size.
pub const SIGMA: f32 = 0.4;

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct Key {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
    /// 0–25 for a–z, anything else for keys that keep their exact shape.
    pub letter: u8,
}

impl Key {
    /// Distance from the centre in key sizes, per axis.
    fn offset(&self, x: f32, y: f32) -> (f32, f32) {
        ((x - self.x) / self.width, (y - self.y) / self.height)
    }
    fn covers(&self, x: f32, y: f32, scale: f32) -> bool {
        let (dx, dy) = self.offset(x, y);
        dx.abs() <= scale / 2.0 && dy.abs() <= scale / 2.0
    }
}

/// `touched` is the key visually under the finger. Returns the key to press.
pub fn resolve(x: f32, y: f32, keys: &[Key], touched: usize, probabilities: &[f32; SYMBOLS], strength: f32) -> usize {
    let Some(visual) = keys.get(touched) else { return touched };
    let is_letter = |k: &Key| usize::from(k.letter) < OTHER;
    if strength <= 0.0 || !is_letter(visual) || visual.covers(x, y, CORE) {
        return touched;
    }
    let score = |k: &Key| {
        let (dx, dy) = k.offset(x, y);
        let p = probabilities[usize::from(k.letter)].max(1e-6);
        -(dx * dx + dy * dy) / (2.0 * SIGMA * SIGMA) + strength * p.ln()
    };
    let mut best = (touched, score(visual));
    for (i, key) in keys.iter().enumerate() {
        if i != touched && is_letter(key) && key.covers(x, y, REACH) {
            let s = score(key);
            if s > best.1 {
                best = (i, s);
            }
        }
    }
    best.0
}
