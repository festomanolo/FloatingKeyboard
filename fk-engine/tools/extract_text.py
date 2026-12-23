#!/usr/bin/env python3
"""extract_text.py <dump.xml.bz2> <out.txt> [max_sentences]

Turns a Wikimedia dump into plain sentences, one per line. Kiswahili Wikipedia has many
near-identical bot-made stubs, so sentences sharing an opening are capped.
"""
import bz2, collections, html, re, sys

MAX_SAME_OPENING = 15
TEXT = re.compile(r"<text[^>]*>(.*?)</text>", re.S)
DROP = [re.compile(p, re.S | re.I) for p in (
    r"<!--.*?-->", r"<ref[^>/]*/>", r"<ref.*?</ref>", r"<(math|gallery|table|pre|nowiki|source)\b.*?</\1>",
    r"\{\|.*?\|\}", r"<[^>]+>", r"\[https?://\S+\s*\]", r"https?://\S+", r"^[=*#:;|!].*?$")]
DROP[-1] = re.compile(r"^[=*#:;|!].*$", re.M)
TEMPLATE = re.compile(r"\{\{[^{}]*\}\}")
FILELINK = re.compile(r"\[\[[^\[\]|]*:[^\[\]]*\]\]")
LINK = re.compile(r"\[\[(?:[^\[\]|]*\|)?([^\[\]|]*)\]\]")
EXTLINK = re.compile(r"\[https?://\S+\s+([^\]]*)\]")


def clean(text):
    text = html.unescape(html.unescape(text))
    for _ in range(6):
        text, n = TEMPLATE.subn(" ", text)
        if not n:
            break
    text = EXTLINK.sub(r"\1", text)
    for pattern in DROP:
        text = pattern.sub(" ", text)
    text = LINK.sub(lambda m: m.group(0) if ":" in m.group(0).split("|")[0] else m.group(1), text)
    text = FILELINK.sub(" ", text)
    return text.replace("'''", "").replace("''", "").replace("’", "'")


def pages(path):
    buffer, inside, article = [], False, False
    with bz2.open(path, "rt", encoding="utf-8", errors="ignore") as f:
        for line in f:
            if "<ns>" in line:
                article = "<ns>0</ns>" in line
            if "<text" in line:
                inside, buffer = True, []
            if inside:
                buffer.append(line)
                if "</text>" in line:
                    inside = False
                    match = TEXT.search("".join(buffer))
                    if article and match and not match.group(1).lstrip().lower().startswith("#"):
                        yield match.group(1)


def main():
    source, target = sys.argv[1:3]
    limit = int(sys.argv[3]) if len(sys.argv) > 3 else 400_000
    openings, seen, written = collections.Counter(), set(), 0
    with open(target, "w", encoding="utf-8") as out:
        for page in pages(source):
            for paragraph in clean(page).split("\n"):
                for sentence in re.split(r"(?<=[.!?])\s+", paragraph):
                    sentence = " ".join(sentence.split())
                    words = re.findall(r"[A-Za-z']+", sentence)
                    if not 4 <= len(words) <= 60 or re.search(r"[{}\[\]|=<>]", sentence):
                        continue
                    if sum(c.isascii() for c in sentence) < 0.97 * len(sentence):
                        continue
                    opening = " ".join(words[1:4]).lower()
                    key = " ".join(words).lower()
                    if openings[opening] >= MAX_SAME_OPENING or key in seen:
                        continue
                    openings[opening] += 1
                    seen.add(key)
                    out.write(sentence + "\n")
                    written += 1
                    if written >= limit:
                        return print(written, "sentences")
    print(written, "sentences")


main()
