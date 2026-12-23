//! bench <en.bin> <sw.bin> <en-held-out.txt> <sw-held-out.txt>
//! Replays unseen text as noisy taps on the Touch layout and compares error rates.

use fk_engine::{model::{tokens, SYMBOLS}, tap, Engine, Language};
use std::{env, error::Error, fs, time::Instant};

/// xorshift64*, seeded, so every run gives the same numbers.
struct Rng(u64);
impl Rng {
    fn uniform(&mut self) -> f32 {
        self.0 ^= self.0 >> 12;
        self.0 ^= self.0 << 25;
        self.0 ^= self.0 >> 27;
        ((self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 40) as f32 + 0.5) / (1u64 << 24) as f32
    }
    fn gaussian(&mut self) -> f32 {
        (-2.0 * self.uniform().ln()).sqrt() * (std::f32::consts::TAU * self.uniform()).cos()
    }
}

/// The letter keys of the Touch layout at 1100 × 270 (same proportions as KeyLayouts.swift).
fn letters() -> Vec<tap::Key> {
    let (unit, height, gap) = (91.0, 62.75, 5.0);
    let mut keys = Vec::new();
    for (row, (inset, letters)) in [(0.0, "qwertyuiop"), (50.0, "asdfghjkl"), (141.0, "zxcvbnm")].iter().enumerate() {
        for (i, c) in letters.bytes().enumerate() {
            keys.push(tap::Key {
                x: inset + i as f32 * (unit + gap) + unit / 2.0,
                y: row as f32 * (height + gap) + height / 2.0,
                width: unit, height, letter: c - b'a',
            });
        }
    }
    keys
}

struct Score { taps: u32, off: u32, on: u32 }

fn run(engine: &Engine, sentences: &[String], sigma: f32, strength: f32, keys: &[tap::Key]) -> Score {
    let mut rng = Rng(0x9E37_79B9_7F4A_7C15);
    let mut score = Score { taps: 0, off: 0, on: 0 };
    for sentence in sentences {
        // The context is what was actually typed, mistakes included.
        let mut typed = String::new();
        for c in sentence.bytes() {
            let Some(want) = keys.iter().position(|k| k.letter + b'a' == c) else { typed.push(char::from(c)); continue };
            // Noise is relative to key height: a finger is as wide as it is tall.
            let x = keys[want].x + rng.gaussian() * sigma * keys[want].height;
            let y = keys[want].y + rng.gaussian() * sigma * keys[want].height;
            score.taps += 1;
            let touched = keys.iter().position(|k| (x - k.x).abs() <= k.width / 2.0 + 2.5 && (y - k.y).abs() <= k.height / 2.0 + 2.5);
            // Landed on a non-letter key: wrong either way.
            let Some(touched) = touched else { score.off += 1; score.on += 1; typed.push(char::from(c)); continue };
            let p = engine.next_letters(&typed).unwrap_or([0.0; SYMBOLS]);
            let chosen = tap::resolve(x, y, keys, touched, &p, strength);
            score.off += u32::from(touched != want);
            score.on += u32::from(chosen != want);
            typed.push(char::from(keys[chosen].letter + b'a'));
        }
    }
    score
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = env::args().skip(1).collect();
    let [en_model, sw_model, en_text, sw_text] = args.as_slice() else {
        return Err("usage: bench <en.bin> <sw.bin> <en.txt> <sw.txt>".into());
    };
    let mut engine = Engine::default();
    if !engine.load(Language::English, &fs::read(en_model)?) || !engine.load(Language::Kiswahili, &fs::read(sw_model)?) {
        return Err("a model did not load".into());
    }
    let read = |path: &str| -> Result<Vec<String>, Box<dyn Error>> {
        let text = fs::read_to_string(path)?;
        let all: Vec<String> = text.lines().map(|l| tokens(l).collect::<Vec<_>>().join(" ")).filter(|l| l.len() > 20).collect();
        let step = (all.len() / 1000).max(1);
        Ok(all.into_iter().step_by(step).take(1000).collect())
    };
    let (en, sw) = (read(en_text)?, read(sw_text)?);
    // Switches language mid-sentence.
    let half = |s: &str, first: bool| {
        let words: Vec<&str> = s.split(' ').collect();
        let mid = words.len() / 2;
        if first { words[..mid].join(" ") } else { words[mid..].join(" ") }
    };
    let mixed: Vec<String> = en.iter().zip(&sw).enumerate()
        .map(|(i, (e, s))| if i % 2 == 0 { half(s, true) + " " + &half(e, false) } else { half(e, true) + " " + &half(s, false) })
        .collect();

    let keys = letters();
    println!("| Text | Noise | Off | Light | Normal | Strong |\n|---|---|---|---|---|---|");
    // One thread per text; results are printed in order.
    let (engine_ref, keys_ref) = (&engine, &keys);
    std::thread::scope(|scope| {
        let jobs: Vec<_> = [("English", &en), ("Kiswahili", &sw), ("Mixed", &mixed)]
            .into_iter()
            .map(|(name, text)| scope.spawn(move || {
                let mut table = String::new();
                for sigma in [0.05, 0.20, 0.27, 0.35] {
                    let rate = |n: u32, s: &Score| format!("{:.2}%", 100.0 * n as f32 / s.taps as f32);
                    let r: Vec<Score> = [0.5, 1.0, 1.6].iter().map(|&l| run(engine_ref, text, sigma, l, keys_ref)).collect();
                    table += &format!("| {name} | {sigma:.2} | {} | {} | {} | {} |\n", rate(r[0].off, &r[0]), rate(r[0].on, &r[0]), rate(r[1].on, &r[1]), rate(r[2].on, &r[2]));
                }
                table
            }))
            .collect();
        for job in jobs {
            if let Ok(table) = job.join() { print!("{table}"); }
        }
    });

    // Letters saved by the three suggestions.
    for (name, text) in [("English", &en), ("Kiswahili", &sw), ("Mixed", &mixed)] {
        let (mut typed, mut total) = (0usize, 0usize);
        for sentence in text.iter().take(200) {
            let mut before = String::new();
            for word in sentence.split(' ') {
                let need = (0..word.len()).find(|&n| engine.complete(&format!("{before}{}", &word[..n]), 3).iter().any(|w| w == word));
                typed += need.map_or(word.len(), |n| n + 1);
                total += word.len();
                before = before + word + " ";
            }
        }
        println!("{name}: suggestions save {:.0}% of key presses", 100.0 - 100.0 * typed as f32 / total as f32);
    }
    let start = Instant::now();
    let mut calls = 0;
    for s in en.iter().chain(&sw).take(2000) { std::hint::black_box(engine.next_letters(s)); calls += 1; }
    println!("next_letters: {:.1} µs per call", start.elapsed().as_secs_f64() * 1e6 / f64::from(calls));
    let start = Instant::now();
    for s in en.iter().chain(&sw).take(2000) { std::hint::black_box(engine.complete(&s[..s.len() - 2], 3)); }
    println!("complete: {:.1} µs per call", start.elapsed().as_secs_f64() * 1e6 / f64::from(calls));
    Ok(())
}
