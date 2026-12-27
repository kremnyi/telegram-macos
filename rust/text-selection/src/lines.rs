use crate::{Refusal, Result};
use std::ops::Range;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Debug)]
pub struct Line {
    pub range: Range<usize>,
    pub origin: Point,
    pub width: f64,
    pub metrics_width: f64,
    pub descent: f64,
    pub leading: f64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    fn union(self, other: Self) -> Self {
        let x = self.x.min(other.x);
        let y = self.y.min(other.y);
        let right = (self.x + self.width).max(other.x + other.width);
        let bottom = (self.y + self.height).max(other.y + other.height);
        Self { x, y, width: right - x, height: bottom - y }
    }
}

fn intersection(a: &Range<usize>, b: &Range<usize>) -> Option<Range<usize>> {
    let part = a.start.max(b.start)..a.end.min(b.end);
    (!part.is_empty()).then_some(part)
}

pub struct Layout<'a> {
    lines: &'a [Line],
    height: f64,
    length: usize,
}

impl<'a> Layout<'a> {
    pub fn new(lines: &'a [Line], height: f64, length: usize) -> Result<Self> {
        if length > isize::MAX as usize || lines.iter().any(|l| l.range.start > l.range.end || l.range.end > length) {
            return Err(Refusal::Range);
        }
        if !height.is_finite()
            || height < 0.0
            || lines.iter().any(|l| {
                ![l.origin.x, l.origin.y, l.width, l.metrics_width, l.descent, l.leading].iter().all(|v| v.is_finite())
                    || height + (l.descent - l.leading).ceil() < 0.0
            })
        {
            return Err(Refusal::Geometry);
        }
        Ok(Self { lines, height, length })
    }

    pub fn line_index(&self, y: f64) -> Option<usize> {
        if self.lines.is_empty() {
            return None;
        }
        if y == f64::MAX {
            return Some(self.lines.len() - 1);
        }
        if y == 0.0 {
            return Some(0);
        }
        let y = y + 5.0 + self.height / 2.0;
        let mut closest = 0;
        let mut distance = f64::MAX;
        for (i, line) in self.lines.iter().enumerate() {
            let top = line.origin.y;
            if y >= top && y < top + self.height {
                return Some(i);
            }
            let d = (y - (top + self.height / 2.0)).abs();
            if d < distance {
                distance = d;
                closest = i;
            }
        }
        Some(closest)
    }

    pub fn hit(&self, p: Point, at: impl Fn(usize, Point) -> isize) -> Option<(usize, usize)> {
        let i = self.line_index(p.y)?;
        self.hit_in_line(p, i, self.lines[i].origin.x, at)
    }

    pub fn hit_in_line(
        &self,
        p: Point,
        i: usize,
        line_x: f64,
        at: impl Fn(usize, Point) -> isize,
    ) -> Option<(usize, usize)> {
        let line = self.lines.get(i)?;
        let x = p.x - line_x;
        if self.length == 0 || !(x >= 0.0 && x < line.metrics_width) {
            return None;
        }
        let index = at(i, Point { x, y: p.y }).max(0) as usize;
        Some((index.min(self.length - 1), i))
    }

    pub fn character_index(&self, p: Point, i: usize, at: impl Fn(usize, Point) -> isize) -> Option<usize> {
        let line = self.lines.get(i)?;
        let x = p.x - line.origin.x;
        if !x.is_finite() || x >= line.width {
            return None;
        }
        let index = usize::try_from(at(i, Point { x, y: p.y })).ok()?;
        if index == self.length { index.checked_sub(1) } else { Some(index) }
    }

    pub fn selected(
        &self,
        start: Point,
        current: Point,
        pens: Option<&[f64]>,
        at: impl Fn(usize, Point) -> isize,
    ) -> Result<Option<Range<usize>>> {
        if self.lines.is_empty() || [start.x, start.y, current.x, current.y].contains(&-1.0) {
            return Ok(None);
        }
        let first = self.line_index(start.y).ok_or(Refusal::Line)?;
        let last = self.line_index(current.y).ok_or(Refusal::Line)?;
        let (lo, hi, a, b) = if first <= last { (first, last, start, current) } else { (last, first, current, start) };
        let index = |i: usize, p: Point| -> Result<usize> {
            let pen = match pens {
                Some(xs) => *xs.get(i).ok_or(Refusal::Line)?,
                None => self.lines[i].origin.x,
            };
            let x = p.x - pen;
            if !x.is_finite() {
                return Err(Refusal::Geometry);
            }
            let value = at(i, Point { x, y: p.y });
            usize::try_from(value).ok().filter(|&v| v <= self.length).ok_or(Refusal::Index)
        };
        let mut lower = usize::MAX;
        let mut length = 0usize;
        for (i, line) in self.lines.iter().enumerate().take(hi + 1).skip(lo) {
            let r = &line.range;
            let left = if i == lo { index(i, a)? } else { r.start };
            let right = if i == hi { index(i, b)? } else { r.end };
            if left != right {
                lower = lower.min(left.min(right));
                length = length.checked_add(left.abs_diff(right)).ok_or(Refusal::Range)?;
            }
        }
        if length == 0 {
            return Ok(None);
        }
        let end = lower.checked_add(length).filter(|&n| n <= self.length).ok_or(Refusal::Range)?;
        Ok(Some(lower..end))
    }

    pub fn selection_rects(
        &self,
        range: Range<usize>,
        offset: impl Fn(usize, usize) -> Option<f64>,
    ) -> Result<Vec<Rect>> {
        let mut result = Vec::new();
        let mut remaining = range;
        for i in 0..self.lines.len() {
            if let Some(rect) = self.selection_rect(i, &mut remaining, &offset)? {
                result.push(rect);
            }
        }
        Ok(result)
    }

    pub fn selection_rect(
        &self,
        i: usize,
        remaining: &mut Range<usize>,
        offset: impl Fn(usize, usize) -> Option<f64>,
    ) -> Result<Option<Rect>> {
        let line = self.lines.get(i).ok_or(Refusal::Line)?;
        if !line.range.contains(&remaining.start) && !remaining.contains(&line.range.start) {
            return Ok(None);
        }
        let stop = remaining.end.min(line.range.end);
        let begin = remaining.start;
        let start = offset(i, begin).filter(|x| x.is_finite()).ok_or(Refusal::Offset)?;
        let mut end = offset(i, stop).filter(|x| x.is_finite()).ok_or(Refusal::Offset)?;
        let mut pos = stop;
        while begin < stop && end == 0.0 && pos > 1 {
            pos -= 1;
            end = offset(i, pos).filter(|x| x.is_finite()).ok_or(Refusal::Offset)?;
        }
        remaining.start = stop;
        Ok(Some(Rect {
            x: line.origin.x + start,
            y: line.origin.y - self.height + self.height * 0.12,
            width: end - start,
            height: self.height + (line.descent - line.leading).ceil(),
        }))
    }

    pub fn frame(&self, range: Range<usize>, offset: impl Fn(usize, usize) -> Option<f64>) -> Result<Option<Rect>> {
        let mut frame: Option<Rect> = None;
        for (i, line) in self.lines.iter().enumerate() {
            let Some(part) = intersection(&line.range, &range) else {
                continue;
            };
            let start = offset(i, part.start).filter(|x| x.is_finite()).ok_or(Refusal::Offset)?;
            let end = offset(i, part.end).filter(|x| x.is_finite()).ok_or(Refusal::Offset)?;
            let rect = Rect {
                x: line.origin.x + start.min(end),
                y: line.origin.y - self.height + 2.0,
                width: (end - start).abs(),
                height: self.height + (line.descent - line.leading).ceil(),
            };
            frame = Some(frame.map_or(rect, |f| f.union(rect)));
        }
        Ok(frame)
    }

    pub fn rect(&self, range: Range<usize>, i: usize, offset: impl Fn(usize, usize) -> Option<f64>) -> Result<Rect> {
        let line = self.lines.get(i).ok_or(Refusal::Line)?;
        match intersection(&range, &line.range) {
            Some(part) => Ok(self.frame(part, offset)?.unwrap_or_default()),
            None => Ok(Rect::default()),
        }
    }
}
