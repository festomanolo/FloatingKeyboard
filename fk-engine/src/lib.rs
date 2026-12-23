//! Language engine for FloatingKeyboard. Works in memory only: no files, no network.

pub mod engine;
pub mod model;
pub mod tap;

pub use engine::{Engine, Language};

/// C interface, declared in `include/fk_engine.h`.
///
/// Every function accepts null pointers and answers "nothing" for them. Pointers that are not
/// null must be valid for the given length, and an engine must not be used from two threads at once.
pub mod ffi {
    use crate::{model::SYMBOLS, tap, Engine, Language};
    use std::slice;

    unsafe fn bytes<'a>(ptr: *const u8, len: usize) -> Option<&'a [u8]> {
        // SAFETY: the caller guarantees `len` readable bytes at a non-null `ptr`.
        (!ptr.is_null()).then(|| unsafe { slice::from_raw_parts(ptr, len) })
    }

    unsafe fn text<'a>(ptr: *const u8, len: usize) -> Option<&'a str> {
        std::str::from_utf8(unsafe { bytes(ptr, len) }?).ok()
    }

    fn language(code: u8) -> Language {
        match code {
            1 => Language::English,
            2 => Language::Kiswahili,
            _ => Language::Auto,
        }
    }

    #[no_mangle]
    pub extern "C" fn fk_engine_new() -> *mut Engine {
        Box::into_raw(Box::default())
    }

    /// # Safety
    /// `engine` must come from `fk_engine_new` and not be used afterwards.
    #[no_mangle]
    pub unsafe extern "C" fn fk_engine_free(engine: *mut Engine) {
        if !engine.is_null() {
            drop(unsafe { Box::from_raw(engine) });
        }
    }

    /// # Safety
    /// See the module documentation.
    #[no_mangle]
    pub unsafe extern "C" fn fk_engine_load(engine: *mut Engine, lang: u8, data: *const u8, len: usize) -> bool {
        match (unsafe { engine.as_mut() }, unsafe { bytes(data, len) }) {
            (Some(engine), Some(data)) => engine.load(language(lang), data),
            _ => false,
        }
    }

    /// # Safety
    /// See the module documentation.
    #[no_mangle]
    pub unsafe extern "C" fn fk_set_language(engine: *mut Engine, lang: u8) {
        if let Some(engine) = unsafe { engine.as_mut() } {
            engine.set_language(language(lang));
        }
    }

    /// Writes 27 probabilities: a–z, then "anything else".
    ///
    /// # Safety
    /// `out` must have room for 27 floats. See the module documentation.
    #[no_mangle]
    pub unsafe extern "C" fn fk_next_letters(engine: *const Engine, utf8: *const u8, len: usize, out: *mut f32) -> bool {
        let (Some(engine), Some(text)) = (unsafe { engine.as_ref() }, unsafe { text(utf8, len) }) else { return false };
        let Some(p) = engine.next_letters(text) else { return false };
        if out.is_null() {
            return false;
        }
        unsafe { slice::from_raw_parts_mut(out, SYMBOLS) }.copy_from_slice(&p);
        true
    }

    /// Writes up to `limit` words separated by newlines; returns the number of bytes written.
    ///
    /// # Safety
    /// `out` must have room for `capacity` bytes. See the module documentation.
    #[no_mangle]
    pub unsafe extern "C" fn fk_complete(
        engine: *const Engine, utf8: *const u8, len: usize, limit: usize, out: *mut u8, capacity: usize,
    ) -> usize {
        let (Some(engine), Some(text)) = (unsafe { engine.as_ref() }, unsafe { text(utf8, len) }) else { return 0 };
        let joined = engine.complete(text, limit).join("\n");
        if out.is_null() || joined.len() > capacity {
            return 0;
        }
        unsafe { slice::from_raw_parts_mut(out, joined.len()) }.copy_from_slice(joined.as_bytes());
        joined.len()
    }

    /// # Safety
    /// See the module documentation.
    #[no_mangle]
    pub unsafe extern "C" fn fk_learn(engine: *mut Engine, utf8: *const u8, len: usize, count: u32) {
        if let (Some(engine), Some(word)) = (unsafe { engine.as_mut() }, unsafe { text(utf8, len) }) {
            engine.learn(word, count);
        }
    }

    /// # Safety
    /// See the module documentation.
    #[no_mangle]
    pub unsafe extern "C" fn fk_forget_all(engine: *mut Engine) {
        if let Some(engine) = unsafe { engine.as_mut() } {
            engine.forget_all();
        }
    }

    /// Returns the index of the key a touch meant; `touched` is the key visually under it.
    ///
    /// # Safety
    /// `keys` must hold `count` keys and `probabilities` 27 floats.
    #[no_mangle]
    pub unsafe extern "C" fn fk_resolve_key(
        x: f32, y: f32, keys: *const tap::Key, count: usize, touched: usize, probabilities: *const f32, strength: f32,
    ) -> usize {
        if keys.is_null() || probabilities.is_null() {
            return touched;
        }
        let keys = unsafe { slice::from_raw_parts(keys, count) };
        match <&[f32; SYMBOLS]>::try_from(unsafe { slice::from_raw_parts(probabilities, SYMBOLS) }) {
            Ok(p) => tap::resolve(x, y, keys, touched, p, strength),
            Err(_) => touched,
        }
    }
}
