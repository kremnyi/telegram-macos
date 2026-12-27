use crate::{Refusal, Result};
use std::{borrow::Cow, ops::Range};

pub fn known(
    matches: &[Range<usize>],
    length: usize,
    mut has_title: impl FnMut(Range<usize>) -> bool,
) -> Result<Vec<Range<usize>>> {
    let mut end = 0;
    let mut result = Vec::new();
    for span in matches {
        if span.start < end || span.start > span.end || span.end > length {
            return Err(Refusal::Range);
        }
        end = span.end;
        if has_title(span.clone()) {
            result.push(span.clone());
        }
    }
    Ok(result)
}

pub fn expansions<T>(
    known: &[Range<usize>],
    mut expanded: impl FnMut(Range<usize>) -> Option<T>,
) -> impl Iterator<Item = (Range<usize>, T)> {
    known.iter().rev().filter_map(move |span| expanded(span.clone()).map(|value| (span.clone(), value)))
}

fn valid(range: &Range<usize>) -> bool {
    range.start <= range.end && range.start < isize::MAX as usize && range.end <= isize::MAX as usize
}

pub fn adjust(mut proposed: Range<usize>, previous: Option<usize>, tokens: &[Range<usize>]) -> Range<usize> {
    if tokens.is_empty() || !valid(&proposed) {
        return proposed;
    }
    if let Some(old) = previous
        && proposed.is_empty()
    {
        let caret = proposed.start;
        if let Some(token) = tokens.iter().find(|t| valid(t) && t.start < caret && caret < t.end) {
            let left = caret < old || (caret == old && caret - token.start <= token.end - caret);
            let target = if left { token.start } else { token.end };
            return target..target;
        }
        return proposed;
    }
    let mut ordered = Cow::Borrowed(tokens);
    if !tokens.is_sorted_by_key(|r| r.start) {
        ordered.to_mut().sort_by_key(|r| r.start);
    }
    for token in ordered.iter().filter(|t| valid(t)) {
        if token.start >= proposed.end {
            break;
        }
        if proposed.start < token.end {
            if proposed.is_empty() {
                proposed = token.end..token.end;
            } else {
                proposed = proposed.start.min(token.start)..proposed.end.max(token.end);
            }
        }
    }
    proposed
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Clipboard {
    Native,
    CopyAttributed,
    CopyExpanded,
    CopyThenDelete,
    Plain,
    Handled,
}

pub fn clipboard(selection: Option<Range<usize>>, tokens: &[Range<usize>], cut: bool, delegate: bool) -> Clipboard {
    let overlap = selection
        .filter(valid)
        .is_some_and(|s| tokens.iter().any(|t| valid(t) && s.start.max(t.start) < s.end.min(t.end)));
    match (overlap, cut, delegate) {
        (true, true, _) => Clipboard::CopyThenDelete,
        (true, false, _) => Clipboard::CopyExpanded,
        (false, false, true) => Clipboard::CopyAttributed,
        _ => Clipboard::Native,
    }
}

pub fn copy_result(expanded: bool, accepted: bool) -> Clipboard {
    if accepted {
        Clipboard::Handled
    } else if expanded {
        Clipboard::Plain
    } else {
        Clipboard::Native
    }
}
