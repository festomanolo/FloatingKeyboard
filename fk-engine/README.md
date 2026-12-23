# fk-engine

Next-letter prediction, word completion and touch correction for FloatingKeyboard, in English
and Kiswahili. In memory only: no files, no network. Xcode builds it through
`build-universal.sh`, which needs [Rust](https://rustup.rs) with both Mac targets:

    rustup target add aarch64-apple-darwin x86_64-apple-darwin

Test: `cargo test --release` and `cargo clippy --all-targets -- -D warnings`

## Rebuilding the models

Get `swwiki-latest-pages-articles.xml.bz2` and `enwikinews-latest-pages-articles.xml.bz2` from
dumps.wikimedia.org, then for each language:

    python3 tools/extract_text.py <dump.xml.bz2> sw.txt 500000
    cargo run --release --bin build_model sw.txt ../FloatingKeyboard/Models/sw.fkm sw.held

Benchmark: `cargo run --release --bin bench <en.fkm> <sw.fkm> <en.held> <sw.held>`
