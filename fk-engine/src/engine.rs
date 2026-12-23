//! Blends the languages and turns typed text into predictions.

use crate::model::{symbols, Model, MAX_CONTEXT, OTHER, SYMBOLS};
use std::collections::HashMap;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Language {
    Auto,
    English,
    Kiswahili,
}

#[derive(Default)]
pub struct Engine {
    english: Option<Model>,
    kiswahili: Option<Model>,
    language: Option<Language>,
    personal: HashMap<String, u32>,
}

/// How many recent letters vote on the language.
const LANGUAGE_WINDOW: usize = 28;

/// Splits "I am typ" into the previous word and the word being typed.
fn split(text: &str) -> (Option<String>, String) {
    let start = text.rfind(|c: char| !(c.is_alphanumeric() || c == '\'')).map_or(0, |i| {
        i + text[i..].chars().next().map_or(1, char::len_utf8)
    });
    let current = text[start..].to_ascii_lowercase();
    // A sentence end breaks the link to the previous word.
    let before = text[..start].trim_end_matches(' ');
    let previous = match before.chars().last() {
        Some(c) if c.is_alphanumeric() || c == '\'' || c == ',' => crate::model::tokens(before).last(),
        _ => None,
    };
    (previous, current)
}

/// Only the end of the text matters; keeps every call short.
fn tail(text: &str) -> &str {
    let mut start = text.len().saturating_sub(120);
    while !text.is_char_boundary(start) {
        start += 1;
    }
    &text[start..]
}

impl Engine {
    pub fn load(&mut self, language: Language, bytes: &[u8]) -> bool {
        let Some(model) = Model::parse(bytes) else { return false };
        match language {
            Language::English => self.english = Some(model),
            Language::Kiswahili => self.kiswahili = Some(model),
            Language::Auto => return false,
        }
        true
    }

    pub fn set_language(&mut self, language: Language) {
        self.language = Some(language);
    }

    /// Models with their weights, which sum to 1.
    fn weighted(&self, symbols: &[u8]) -> Vec<(&Model, f32)> {
        match (&self.english, &self.kiswahili, self.language.unwrap_or(Language::Auto)) {
            (Some(m), _, Language::English) | (_, Some(m), Language::Kiswahili) => vec![(m, 1.0)],
            (Some(en), Some(sw), _) => {
                let start = symbols.len().saturating_sub(LANGUAGE_WINDOW).max(1);
                // Bits in favour of English; older letters count for less.
                let mut lead = 0.0f32;
                for i in start..symbols.len() {
                    let context = &symbols[i.saturating_sub(MAX_CONTEXT)..i];
                    lead = lead * 0.95 + en.letter_log2(context, symbols[i]) - sw.letter_log2(context, symbols[i]);
                }
                // Never fully rule a language out: people switch mid-sentence.
                let w = (1.0 / (1.0 + (-lead * 0.7).exp2())).clamp(0.03, 0.97);
                vec![(en, w), (sw, 1.0 - w)]
            }
            (Some(m), None, _) | (None, Some(m), _) => vec![(m, 1.0)],
            (None, None, _) => vec![],
        }
    }

    pub fn next_letters(&self, text: &str) -> Option<[f32; SYMBOLS]> {
        let text = tail(text);
        let symbols = symbols(text);
        let (_, prefix) = split(text);
        let context = &symbols[symbols.len().saturating_sub(MAX_CONTEXT)..];
        let models = self.weighted(&symbols);
        if models.is_empty() {
            return None;
        }
        let mut out = [0.0; SYMBOLS];
        for (model, weight) in models {
            for (o, p) in out.iter_mut().zip(model.next(context, &prefix)) {
                *o += weight * p;
            }
        }
        debug_assert!(out[OTHER] >= 0.0);
        Some(out)
    }

    /// Best completions of the word being typed, or likely next words after a space.
    pub fn complete(&self, text: &str, limit: usize) -> Vec<String> {
        let text = tail(text);
        let (previous, prefix) = split(text);
        let mut scores: HashMap<&str, f32> = HashMap::new();
        for (model, weight) in self.weighted(&symbols(text)) {
            model.completions(previous.as_deref(), &prefix, |word, p| *scores.entry(word).or_default() += weight * p);
        }
        if !prefix.is_empty() {
            for (word, &n) in self.personal.iter().filter(|(w, _)| w.starts_with(&prefix)) {
                *scores.entry(word).or_default() += 2e-4 * (n.min(20) as f32);
            }
        }
        scores.remove(prefix.as_str());
        let mut ranked: Vec<(&str, f32)> = scores.into_iter().filter(|(w, _)| w.len() > 1).collect();
        ranked.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(b.0)));
        ranked.into_iter().take(limit).map(|(w, _)| w.to_owned()).collect()
    }

    pub fn learn(&mut self, word: &str, count: u32) {
        let word = word.to_ascii_lowercase();
        if (2..=32).contains(&word.len()) && word.bytes().all(|b| b.is_ascii_lowercase() || b == b'\'') {
            let n = self.personal.entry(word).or_default();
            *n = n.saturating_add(count);
        }
    }

    pub fn forget_all(&mut self) {
        self.personal.clear();
    }
}
