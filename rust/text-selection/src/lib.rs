#![forbid(unsafe_code)]

mod lines;
pub mod tokens;
mod units;

pub use lines::{Layout, Line, Point, Rect};
pub use units::{Granularity, extended, paragraph, unit, word};

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    Range,
    Line,
    Geometry,
    Index,
    Offset,
}

type Result<T> = std::result::Result<T, Refusal>;
