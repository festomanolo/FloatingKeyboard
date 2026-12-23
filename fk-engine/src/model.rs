//! One language: a character n-gram table, a word list and word pairs.
//!
//! File layout (little endian):
//!   "FKM1"
//!   u32 n_contexts, then n_contexts × (u32 key), then n_contexts × [u8; 27]
//!   u32 n_words, then n_words × (u8 len, bytes, u8 log-frequency)   sorted by bytes
//!   u32 n_pairs, then n_pairs × (u16 first, u16 second, u8 log-frequency)  sorted

use std::ops::Range;

pub const SYMBOLS: usize = 27; // a–z, then "other" (space, punctuation, end of word)
pub const OTHER: usize = 26;
pub const MAX_CONTEXT: usize = 5;
const MAGIC: &[u8; 4] = b"FKM1";

pub fn symbol(byte: u8) -> usize {
    match byte {
        b'a'..=b'z' => usize::from(byte - b'a'),
        b'A'..=b'Z' => usize::from(byte - b'A'),
        _ => OTHER,
    }
}

/// Packs up to five symbols; the length is part of the key, so "a" and "aa" differ.
pub fn context_key(symbols: &[u8]) -> u32 {
    symbols.iter().fold(0, |key, &s| key * 28 + u32::from(s) + 1)
}

/// Log-scale byte: 1/16 of a bit per step.
pub fn quantise(p: f32) -> u8 {
    (-p.max(1e-9).log2() * 16.0).round().clamp(0.0, 255.0) as u8
}

fn dequantise(q: u8) -> f32 {
    (-f32::from(q) / 16.0).exp2()
}

pub struct Word {
    pub text: String,
    /// Relative frequency.
    pub p: f32,
}

pub struct Model {
    keys: Vec<u32>,
    rows: Vec<[u8; SYMBOLS]>,
    words: Vec<Word>,
    /// cumulative[i] = total frequency of words[..i]
    cumulative: Vec<f64>,
    pairs: Vec<(u16, u16, f32)>,
}

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn take(&mut self, n: usize) -> Option<&'a [u8]> {
        let (head, tail) = (self.0.get(..n)?, self.0.get(n..)?);
        self.0 = tail;
        Some(head)
    }
    fn u8(&mut self) -> Option<u8> {
        self.take(1)?.first().copied()
    }
    fn u16(&mut self) -> Option<u16> {
        self.take(2)?.try_into().ok().map(u16::from_le_bytes)
    }
    fn u32(&mut self) -> Option<u32> {
        self.take(4)?.try_into().ok().map(u32::from_le_bytes)
    }
}

impl Model {
    /// Returns `None` for anything that is not a complete, well-formed model.
    pub fn parse(bytes: &[u8]) -> Option<Model> {
        let mut r = Reader(bytes);
        if r.take(4)? != MAGIC {
            return None;
        }
        let n = r.u32()? as usize;
        let keys: Vec<u32> = r
            .take(n.checked_mul(4)?)?
            .as_chunks::<4>()
            .0
            .iter()
            .map(|c| u32::from_le_bytes(*c))
            .collect();
        let rows = r.take(n.checked_mul(SYMBOLS)?)?.as_chunks::<SYMBOLS>().0.to_vec();
        // The empty context must exist: it is the final fallback.
        if keys.first() != Some(&0) || !keys.windows(2).all(|w| w[0] < w[1]) {
            return None;
        }

        let mut words = Vec::new();
        for _ in 0..r.u32()? {
            let len = usize::from(r.u8()?);
            let text = std::str::from_utf8(r.take(len)?).ok()?.to_owned();
            words.push(Word { text, p: dequantise_wide(r.u8()?) });
        }
        if !words.windows(2).all(|w| w[0].text < w[1].text) {
            return None;
        }
        let mut cumulative = Vec::with_capacity(words.len() + 1);
        let mut total = 0.0f64;
        cumulative.push(0.0);
        for word in &words {
            total += f64::from(word.p);
            cumulative.push(total);
        }

        let mut pairs = Vec::new();
        for _ in 0..r.u32()? {
            let (a, b, q) = (r.u16()?, r.u16()?, r.u8()?);
            if usize::from(a) >= words.len() || usize::from(b) >= words.len() {
                return None;
            }
            pairs.push((a, b, dequantise(q)));
        }
        r.0.is_empty().then_some(Model { keys, rows, words, cumulative, pairs })
    }

    pub fn words(&self) -> &[Word] {
        &self.words
    }

    /// Letter n-gram row for the longest known suffix of `context` (symbols, oldest first).
    fn row(&self, context: &[u8]) -> &[u8; SYMBOLS] {
        for start in context.len().saturating_sub(MAX_CONTEXT)..context.len() {
            if let Ok(i) = self.keys.binary_search(&context_key(&context[start..])) {
                return &self.rows[i];
            }
        }
        &self.rows[0]
    }

    pub fn letter_log2(&self, context: &[u8], next: u8) -> f32 {
        -f32::from(self.row(context)[usize::from(next)]) / 16.0
    }

    pub fn prefix_range(&self, prefix: &str) -> Range<usize> {
        let start = self.words.partition_point(|w| w.text.as_str() < prefix);
        let len = self.words[start..].partition_point(|w| w.text.starts_with(prefix));
        start..start + len
    }

    fn mass(&self, range: &Range<usize>) -> f32 {
        (self.cumulative[range.end] - self.cumulative[range.start]) as f32
    }

    /// P(next symbol): letter statistics, sharpened by the words that start with `prefix`.
    pub fn next(&self, context: &[u8], prefix: &str) -> [f32; SYMBOLS] {
        let row = self.row(context);
        let mut out = [0.0; SYMBOLS];
        for (o, &q) in out.iter_mut().zip(row) {
            *o = dequantise(q);
        }
        if !prefix.is_empty() {
            let range = self.prefix_range(prefix);
            let total = self.mass(&range);
            if total > 0.0 {
                // Trust the word list more when the prefix is common.
                let trust = 0.85 * total / (total + 2e-6);
                let mut rest = 1.0;
                let mut start = range.start;
                for (letter, o) in (b'a'..=b'z').zip(out.iter_mut()) {
                    let words = &self.words[start..range.end];
                    let skip = words.partition_point(|w| w.text.as_bytes().get(prefix.len()).copied().unwrap_or(0) < letter);
                    let len = words[skip..].partition_point(|w| w.text.as_bytes().get(prefix.len()) == Some(&letter));
                    let share = self.mass(&(start + skip..start + skip + len)) / total;
                    start += skip + len;
                    rest -= share;
                    *o = trust * share + (1.0 - trust) * *o;
                }
                out[OTHER] = trust * rest.max(0.0) + (1.0 - trust) * out[OTHER];
            }
        }
        out
    }

    /// Calls `visit(word, probability)` for each completion of `prefix` after `previous`.
    pub fn completions<'a>(&'a self, previous: Option<&str>, prefix: &str, mut visit: impl FnMut(&'a str, f32)) {
        const PAIR_WEIGHT: f32 = 0.7;
        let followers = previous
            .and_then(|p| self.words.binary_search_by(|w| w.text.as_str().cmp(p)).ok())
            .and_then(|i| u16::try_from(i).ok())
            .map(|first| {
                let start = self.pairs.partition_point(|p| p.0 < first);
                let len = self.pairs[start..].partition_point(|p| p.0 == first);
                &self.pairs[start..start + len]
            })
            .unwrap_or(&[]);
        let range = self.prefix_range(prefix);
        for &(_, second, p) in followers {
            let i = usize::from(second);
            if range.contains(&i) {
                visit(&self.words[i].text, PAIR_WEIGHT * p);
            }
        }
        if !prefix.is_empty() {
            for word in &self.words[range] {
                visit(&word.text, (1.0 - PAIR_WEIGHT) * word.p);
            }
        }
    }
}

/// Word frequencies span a wider range than letters: 1/10 of a bit per step.
pub fn quantise_wide(p: f32) -> u8 {
    (-p.max(1e-9).log2() * 10.0).round().clamp(0.0, 255.0) as u8
}
fn dequantise_wide(q: u8) -> f32 {
    (-f32::from(q) / 10.0).exp2()
}

/// Everything needed to write a model file; used by the build tool and by tests.
pub struct Parts {
    pub contexts: Vec<(u32, [f32; SYMBOLS])>,
    pub words: Vec<(String, f32)>,
    pub pairs: Vec<(u16, u16, f32)>,
}

impl Parts {
    pub fn encode(mut self) -> Vec<u8> {
        self.contexts.sort_by_key(|c| c.0);
        self.pairs.sort_by_key(|p| (p.0, p.1));
        let mut out = MAGIC.to_vec();
        out.extend((self.contexts.len() as u32).to_le_bytes());
        for (key, _) in &self.contexts {
            out.extend(key.to_le_bytes());
        }
        for (_, row) in &self.contexts {
            out.extend(row.iter().map(|&p| quantise(p)));
        }
        out.extend((self.words.len() as u32).to_le_bytes());
        for (word, p) in &self.words {
            out.push(word.len() as u8);
            out.extend(word.as_bytes());
            out.push(quantise_wide(*p));
        }
        out.extend((self.pairs.len() as u32).to_le_bytes());
        for (a, b, p) in &self.pairs {
            out.extend(a.to_le_bytes());
            out.extend(b.to_le_bytes());
            out.push(quantise(*p));
        }
        out
    }
}

/// Trains a model from plain text, one sentence per line.
pub fn train<'a>(lines: impl Iterator<Item = &'a str>) -> Parts {
    use std::collections::HashMap;
    const KEEP: [usize; MAX_CONTEXT + 1] = [1, 27, 729, 12_000, 20_000, 20_000];
    const WORDS: usize = 40_000;
    const PAIRS: usize = 60_000;

    let mut counts: Vec<HashMap<u32, [u32; SYMBOLS]>> = vec![HashMap::new(); MAX_CONTEXT + 1];
    let mut words: HashMap<String, u32> = HashMap::new();
    let mut pairs: HashMap<(String, String), u32> = HashMap::new();
    for line in lines {
        let symbols = symbols(line);
        for (i, &next) in symbols.iter().enumerate() {
            for (len, table) in counts.iter_mut().enumerate().take(i.min(MAX_CONTEXT) + 1) {
                table.entry(context_key(&symbols[i - len..i])).or_insert([0; SYMBOLS])[usize::from(next)] += 1;
            }
        }
        let mut previous: Option<String> = None;
        for word in tokens(line) {
            *words.entry(word.clone()).or_default() += 1;
            if let Some(p) = previous.replace(word.clone()) {
                *pairs.entry((p, word)).or_default() += 1;
            }
        }
    }

    // Witten–Bell: each order leans on the next shorter one in proportion to how little it has seen.
    let mut contexts: Vec<(u32, [f32; SYMBOLS])> = Vec::new();
    let mut shorter: HashMap<u32, [f32; SYMBOLS]> = HashMap::new();
    for (len, table) in counts.into_iter().enumerate() {
        let mut level: Vec<(u32, u32, [f32; SYMBOLS])> = table
            .into_iter()
            .map(|(key, row)| {
                let total: u32 = row.iter().sum();
                let kinds = row.iter().filter(|&&c| c > 0).count() as f32;
                // Dropping the oldest symbol = removing the leading base-28 digit.
                let parent = if len == 0 { None } else { shorter.get(&(key % 28u32.pow(len as u32 - 1))) };
                let mut p = [0.0; SYMBOLS];
                for (i, slot) in p.iter_mut().enumerate() {
                    let back = parent.map_or(1.0 / SYMBOLS as f32, |q| q[i]);
                    *slot = (row[i] as f32 + kinds * back) / (total as f32 + kinds);
                }
                (key, total, p)
            })
            .collect();
        shorter = level.iter().map(|&(key, _, p)| (key, p)).collect();
        level.sort_by_key(|&(key, total, _)| (std::cmp::Reverse(total), key));
        level.truncate(KEEP[len]);
        contexts.extend(level.into_iter().map(|(key, _, p)| (key, p)));
    }

    let total: f32 = words.values().sum::<u32>() as f32;
    let mut kept: Vec<(String, u32)> = words.into_iter().filter(|w| w.1 >= 3).collect();
    kept.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    kept.truncate(WORDS);
    kept.sort();
    let index: HashMap<&str, usize> = kept.iter().enumerate().map(|(i, w)| (w.0.as_str(), i)).collect();
    let mut pair_list: Vec<(u16, u16, u32)> = pairs
        .iter()
        .filter(|p| *p.1 >= 3)
        .filter_map(|((a, b), &n)| {
            let (a, b) = (*index.get(a.as_str())?, *index.get(b.as_str())?);
            Some((u16::try_from(a).ok()?, u16::try_from(b).ok()?, n))
        })
        .collect();
    pair_list.sort_by_key(|p| (std::cmp::Reverse(p.2), p.0, p.1));
    pair_list.truncate(PAIRS);
    let pairs = pair_list
        .into_iter()
        .map(|(a, b, n)| (a, b, n as f32 / kept[usize::from(a)].1 as f32))
        .collect();
    let words = kept.into_iter().map(|(w, n)| (w, n as f32 / total)).collect();
    Parts { contexts, words, pairs }
}

/// Text as symbols, with runs of non-letters collapsed to one.
pub fn symbols(text: &str) -> Vec<u8> {
    let mut out = vec![OTHER as u8];
    for byte in text.bytes() {
        let s = symbol(byte) as u8;
        if usize::from(s) != OTHER || out.last() != Some(&s) {
            out.push(s);
        }
    }
    out
}

/// Lower-case words; an apostrophe inside a word (don't, ng'ombe) belongs to it.
pub fn tokens(text: &str) -> impl Iterator<Item = String> + '_ {
    text.split(|c: char| !(c.is_ascii_alphabetic() || c == '\''))
        .map(|w| w.trim_matches('\'').to_ascii_lowercase())
        .filter(|w| !w.is_empty() && w.len() <= 32)
}
