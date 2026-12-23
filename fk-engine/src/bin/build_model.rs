//! build_model <corpus.txt> <model.bin> <held-out.txt>
//! Every 20th sentence is kept out of training, for the benchmark.

use std::{env, error::Error, fs};

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = env::args().skip(1).collect();
    let [corpus, model, held_out] = args.as_slice() else {
        return Err("usage: build_model <corpus.txt> <model.bin> <held-out.txt>".into());
    };
    let text = fs::read_to_string(corpus)?;
    let (test, train): (Vec<_>, Vec<_>) = text.lines().enumerate().partition(|(i, _)| i % 20 == 0);
    let parts = fk_engine::model::train(train.iter().map(|l| l.1));
    println!("{} sentences, {} words, {} word pairs, {} letter contexts",
             train.len(), parts.words.len(), parts.pairs.len(), parts.contexts.len());
    let bytes = parts.encode();
    fs::write(model, &bytes)?;
    fs::write(held_out, test.iter().map(|l| l.1).collect::<Vec<_>>().join("\n"))?;
    println!("{model}: {:.2} MB", bytes.len() as f64 / 1e6);
    Ok(())
}
