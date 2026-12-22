// Follows a reply through the text it is copying, and guesses what comes next. Where the reply leaves
// the text (a filler dropped, a word capitalised) it finds its place again by the reply's last words,
// and guesses nothing until it has: a wrong guess costs more than none.
pub struct DraftCursor {
    source: Vec<i32>,
    words: Vec<String>,
    said: Vec<String>,
    at: usize,
    size: usize,
    lost: bool,
}

const SMALLEST: usize = 8;
pub const LARGEST: usize = 32;
// One word is enough to find the place this close ahead; further off it takes two.
const NEAR: usize = 12;
const CONTEXT: usize = 4;

impl DraftCursor {
    pub fn new(source: Vec<i32>, text: impl Fn(i32) -> String) -> Self {
        let words = source.iter().map(|&t| plain(&text(t))).collect();
        Self { source, words, said: Vec::new(), at: 0, size: SMALLEST, lost: false }
    }

    pub fn next(&self) -> &[i32] {
        if self.lost { &[] } else { &self.source[self.at..self.source.len().min(self.at + self.size)] }
    }

    // Longer guesses while they hold, short ones after a miss.
    pub fn checked(&mut self, all_right: bool) {
        self.size = if all_right { LARGEST.min(self.size * 2) } else { SMALLEST };
    }

    pub fn accept(&mut self, token: i32, text: &str) {
        let word = plain(text);
        let silent = word.is_empty();
        if !silent {
            self.said.push(word);
        }
        if !self.lost && self.source.get(self.at) == Some(&token) {
            self.at += 1;
            return;
        }
        // Punctuation the reply added stands between two words of the text, so the place holds; if the
        // text has a different mark here, the reply replaced it.
        if silent {
            if self.words.get(self.at).is_some_and(String::is_empty) {
                self.at += 1;
            }
            return;
        }
        let mut best: Option<(usize, usize)> = None;
        for i in 0..self.words.len() {
            let length = self.matching(i);
            if length == 0 || length == 1 && (i < self.at || i >= self.at + NEAR) {
                continue;
            }
            if best.is_none_or(|(l, found)| length > l || length == l && i.abs_diff(self.at) < found.abs_diff(self.at)) {
                best = Some((length, i));
            }
        }
        self.lost = best.is_none();
        if let Some((_, found)) = best {
            self.at = found + 1;
        }
    }

    // How many of the reply's last words end at `end` in the text, up to `CONTEXT`.
    fn matching(&self, end: usize) -> usize {
        let mut source = self.words[..=end].iter().rev().peekable();
        let mut count = 0;
        for said in self.said.iter().rev().take(CONTEXT) {
            while count > 0 && source.peek().is_some_and(|w| w.is_empty()) {
                source.next();
            }
            if source.next() != Some(said) {
                break;
            }
            count += 1;
        }
        count
    }
}

fn plain(token: &str) -> String {
    token.chars().filter(|c| c.is_alphanumeric()).collect::<String>().to_lowercase()
}
