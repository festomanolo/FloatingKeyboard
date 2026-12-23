#![allow(clippy::unwrap_used)]
use fk_engine::{ffi, model::{train, Model, SYMBOLS}, tap, Engine, Language};

const EN: &str = "the cat sat on the mat\nthe keyboard is on the table\nthis is the best keyboard\nthe keyboard types the words\nthe weather is nice";
const SW: &str = "ninakupenda sana rafiki yangu\nninakupenda wewe\nninakuja nyumbani leo\nninakupenda mama\nwatoto wanakuja nyumbani\nwatoto wanasoma nyumbani";

fn engine() -> Engine {
    let mut e = Engine::default();
    let bytes = |t: &str| train(t.lines().cycle().take(40)).encode();
    assert!(e.load(Language::English, &bytes(EN)));
    assert!(e.load(Language::Kiswahili, &bytes(SW)));
    e
}

fn letter(p: &[f32; SYMBOLS], c: u8) -> f32 { p[usize::from(c - b'a')] }

#[test]
fn predicts_next_letter_in_both_languages() {
    let e = engine();
    assert!(letter(&e.next_letters("the keyb").unwrap(), b'o') > 0.6);
    assert!(letter(&e.next_letters("ninaku").unwrap(), b'p') > 0.4);
}

#[test]
fn probabilities_sum_to_about_one() {
    let e = engine();
    for text in ["", "t", "the ", "zzzqx", "ninak", "Habari — ça va? 😀 k", "don't"] {
        let sum: f32 = e.next_letters(text).unwrap().iter().sum();
        assert!((0.9..1.1).contains(&sum), "{text:?} sums to {sum}");
    }
}

#[test]
fn completes_words_and_respects_language() {
    let mut e = engine();
    assert_eq!(e.complete("the keyb", 3)[0], "keyboard");
    assert_eq!(e.complete("Ninaku", 3)[0], "ninakupenda");
    assert!(e.complete("ninaku", 3).contains(&"ninakuja".to_owned()));
    e.set_language(Language::English);
    assert!(e.complete("ninaku", 3).is_empty());
}

#[test]
fn personal_words_are_learned_and_forgotten() {
    let mut e = engine();
    e.learn("Keymanolo", 3);
    assert!(e.complete("keym", 3).contains(&"keymanolo".to_owned()));
    e.learn("p4ssw0rd!", 3);
    assert!(e.complete("p4", 3).is_empty());
    e.forget_all();
    assert!(e.complete("keym", 3).is_empty());
}

#[test]
fn damaged_models_are_rejected() {
    let good = train(EN.lines().cycle().take(40)).encode();
    assert!(Model::parse(&good).is_some());
    for n in 0..good.len() {
        assert!(Model::parse(&good[..n]).is_none());
    }
    let mut long = good.clone();
    long.push(0);
    assert!(Model::parse(&long).is_none());
    assert!(Model::parse(b"FKM1\xff\xff\xff\xff").is_none());
}

fn row() -> Vec<tap::Key> {
    b"ertx".iter().enumerate().map(|(i, &c)| tap::Key {
        x: 50.0 + 100.0 * i as f32, y: 50.0, width: 100.0, height: 100.0,
        letter: if c == b'x' { 255 } else { c - b'a' },
    }).collect()
}

#[test]
fn resizing_follows_the_rules() {
    let keys = row();
    let mut p = [0.001; SYMBOLS];
    p[4] = 0.9; // e is very likely
    // Just inside r, next to e: means e. Off: stays r.
    assert_eq!(tap::resolve(106.0, 50.0, &keys, 1, &p, 1.0), 0);
    assert_eq!(tap::resolve(106.0, 50.0, &keys, 1, &p, 0.0), 1);
    // The middle of r is always r, however strong the prediction.
    for dx in -35..=35 {
        assert_eq!(tap::resolve(150.0 + dx as f32, 50.0, &keys, 1, &p, 100.0), 1);
    }
    // e never reaches past its limit, and other keys are never touched.
    assert_eq!(tap::resolve(120.0, 50.0, &keys, 1, &p, 100.0), 1);
    assert_eq!(tap::resolve(302.0, 50.0, &keys, 3, &p, 100.0), 3);
    assert_eq!(tap::resolve(0.0, 0.0, &keys, 99, &p, 1.0), 99);
}

#[test]
fn c_interface_survives_nulls_and_bad_utf8() {
    use std::ptr::{null, null_mut};
    let mut out = [0f32; SYMBOLS];
    unsafe {
        assert!(!ffi::fk_next_letters(null(), null(), 0, out.as_mut_ptr()));
        let e = ffi::fk_engine_new();
        assert!(!ffi::fk_engine_load(e, 1, null(), 0));
        assert!(!ffi::fk_next_letters(e, [0xffu8].as_ptr(), 1, out.as_mut_ptr()));
        assert_eq!(ffi::fk_complete(e, b"a".as_ptr(), 1, 3, null_mut(), 0), 0);
        ffi::fk_learn(e, null(), 0, 1);
        ffi::fk_engine_free(e);
        ffi::fk_engine_free(null_mut());
    }
}
