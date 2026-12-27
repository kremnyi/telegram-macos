use crate::{Refusal, Result};
use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Granularity {
    Character,
    Word,
    Paragraph,
}

impl Granularity {
    pub fn clicks(count: isize) -> Self {
        match count {
            3.. => Self::Paragraph,
            2 => Self::Word,
            _ => Self::Character,
        }
    }
}

fn checked(range: Range<usize>, len: usize) -> Result<Range<usize>> {
    if range.start <= range.end && range.end <= len { Ok(range) } else { Err(Refusal::Range) }
}

pub fn paragraph(text: &[u16], index: usize, quote: Option<Range<usize>>) -> Result<Range<usize>> {
    let len = text.len();
    if index >= len {
        return Err(Refusal::Index);
    }
    if let Some(block) = quote {
        let block = checked(block, len)?;
        return Ok(block.start.min(len - 1)..(block.end + 1).min(len - 1).max(1));
    }
    let (mut first, mut last) = (index, index);
    let (mut left, mut right) = (false, false);
    while (first > 0 && !left) || (last < len - 1 && !right) {
        left = text[first] == 10;
        right = text[last] == 10;
        if first > 0 && !left {
            first -= 1;
        }
        if last < len - 1 && !right {
            last += 1;
        }
    }
    if right {
        last = last.saturating_sub(1);
    }
    if left {
        first = (first + 1).min(len - 1);
    }
    Ok(first..(last + 1).max(first))
}

pub fn word(
    text: &[u16],
    index: usize,
    link: Option<Range<usize>>,
    quote: impl Fn(usize) -> Option<Range<usize>>,
    alphanumeric: impl Fn(u16) -> bool,
) -> Result<Range<usize>> {
    if index >= text.len() {
        return Err(Refusal::Index);
    }
    if let Some(span) = link.or_else(|| quote(index)) {
        return checked(span, text.len());
    }
    let member = |at: usize| match text[at] {
        95 | 0xd800..=0xdfff | 0xfffd => true,
        c @ 0..=127 => (c as u8).is_ascii_alphanumeric(),
        c => alphanumeric(c),
    };
    if !member(index) {
        return Ok(index..index + 1);
    }
    let (mut first, mut last) = (index, index);
    let end = text.len() - 1;
    loop {
        let back = member(first) && quote(first).is_none();
        let forward = member(last) && quote(last).is_none();
        if back {
            first = first.saturating_sub(1);
        }
        if forward && last < end {
            last += 1;
        }
        if (!back || first == 0) && (!forward || last == end) {
            let start = first + usize::from(!back);
            let stop = last + usize::from(last == end && member(last));
            return Ok(start..stop.max(start));
        }
    }
}

pub fn unit(
    text: &[u16],
    by: Granularity,
    index: isize,
    quote: impl Fn(usize) -> Option<Range<usize>>,
    double_click: impl Fn(usize) -> Option<Range<usize>>,
) -> Result<Option<Range<usize>>> {
    if text.is_empty() {
        return Err(Refusal::Index);
    }
    let at = (index.max(0) as usize).min(text.len() - 1);
    match by {
        Granularity::Character => Ok(Some(at..at + 1)),
        Granularity::Word => double_click(at).map(|r| checked(r, text.len())).transpose(),
        Granularity::Paragraph => paragraph(text, at, quote(at)).map(Some),
    }
}

pub fn extended(
    text: &[u16],
    range: Option<Range<usize>>,
    by: Granularity,
    anchor: Option<usize>,
    quote: impl Fn(usize) -> Option<Range<usize>>,
    double_click: impl Fn(usize) -> Option<Range<usize>>,
) -> Result<Option<Range<usize>>> {
    if by == Granularity::Character || text.is_empty() {
        return Ok(range);
    }
    let mut lower = usize::MAX;
    let mut upper = 0;
    let mut include = |at: usize| -> Result<()> {
        if let Some(r) = unit(text, by, at.min(text.len() - 1) as isize, &quote, &double_click)? {
            lower = lower.min(r.start);
            upper = upper.max(r.end);
        }
        Ok(())
    };
    if let Some(r) = &range {
        if r.start > r.end {
            return Err(Refusal::Range);
        }
        if !r.is_empty() {
            include(r.start)?;
            include(r.end - 1)?;
        }
    }
    if let Some(at) = anchor.filter(|&at| at < text.len()) {
        include(at)?;
    }
    Ok(if upper > lower { Some(lower..upper) } else { range })
}
