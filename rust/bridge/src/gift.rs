#![forbid(unsafe_code)]

use telegram_gift_background::{Background, COLOR_STOPS, Ellipse, Glyph, Gradient, Pattern, Rect};

const MAX_SIDE: f64 = 4096.0;
const MAX_PIXELS: f64 = 8_388_608.0;
const MAX_FRAMES: usize = 64;
const MAX_GLYPH: u32 = 512;

struct Numbers<'a>(&'a [f64]);

fn rect([x, y, width, height]: [f64; 4]) -> Rect {
    Rect {
        x,
        y,
        width,
        height,
    }
}

impl Numbers<'_> {
    fn take<const N: usize>(&mut self) -> Option<[f64; N]> {
        let (first, rest) = self.0.split_first_chunk()?;
        self.0 = rest;
        Some(*first)
    }

    fn ellipse_and_clip(&mut self) -> Option<(Ellipse, Rect)> {
        let ([x, y, across, down], clip) = (self.take()?, self.take()?);
        let (center, radii) = ([x, y], [across, down]);
        Some((Ellipse { center, radii }, rect(clip)))
    }

    fn colors(&mut self) -> Option<[[f64; 3]; COLOR_STOPS]> {
        let mut colors = [[0.0; 3]; COLOR_STOPS];
        for color in &mut colors {
            *color = self.take()?;
        }
        Some(colors)
    }

    fn frames(&mut self) -> Option<Vec<Rect>> {
        let (frames, rest) = self.0.as_chunks();
        self.0 = rest;
        (frames.len() <= MAX_FRAMES).then(|| frames.iter().copied().map(rect).collect())
    }
}

fn fits(width: f64, height: f64) -> bool {
    let (width, height) = (width.ceil(), height.ceil());
    width <= MAX_SIDE && height <= MAX_SIDE && width * height <= MAX_PIXELS
}

pub(crate) fn draw(
    numbers: &[f64],
    alpha: &[u8],
    [glyph_width, glyph_height]: [u32; 2],
    bgra: &mut [u8],
) -> Option<()> {
    let mut numbers = Numbers(numbers);
    let [width, height, scale, corner_radius, fill, gradient, pattern] = numbers.take()?;
    let glyph = Glyph {
        width: glyph_width as usize,
        height: glyph_height as usize,
        alpha,
    };
    if !fits(width * scale, height * scale)
        || glyph_width.max(glyph_height) > MAX_GLYPH
        || alpha.len() != glyph.width * glyph.height
    {
        return None;
    }
    let mut background = Background {
        width,
        height,
        scale,
        corner_radius,
        fill: None,
        gradient: None,
        pattern: None,
    };
    if fill == 1.0 {
        background.fill = Some(numbers.take()?);
    }
    if gradient == 1.0 {
        let ((ellipse, clip), colors) = (numbers.ellipse_and_clip()?, numbers.colors()?);
        background.gradient = Some(Gradient {
            ellipse,
            clip,
            colors,
        });
    }
    let frames;
    if pattern == 1.0 {
        let (ellipse, clip) = numbers.ellipse_and_clip()?;
        let (color, [color_alpha, glyph_alpha]) = (numbers.take()?, numbers.take()?);
        frames = numbers.frames()?;
        background.pattern = Some(Pattern {
            ellipse,
            clip,
            color,
            color_alpha,
            glyph,
            glyph_alpha,
            frames: &frames,
        });
    }
    numbers.0.is_empty().then(|| background.render_into(bgra))?
}

#[cfg(test)]
mod tests {
    use super::*;

    fn white(width: f64, height: f64, scale: f64, length: usize) -> bool {
        let numbers = [width, height, scale, 0.0, 1.0, 0.0, 0.0, 1.0, 1.0, 1.0];
        draw(&numbers, &[], [0, 0], &mut vec![0; length]).is_some()
    }

    #[test]
    fn sizes_far_beyond_a_gift_are_refused() {
        assert!(white(600.0, 240.0, 5.0, 12_032 * 1200));
        assert!(white(4096.0, 2048.0, 1.0, 16_384 * 2048));
        assert!(!white(4096.0, 2049.0, 1.0, 16_384 * 2049));
        assert!(!white(4097.0, 1.0, 1.0, 16_448));
        assert!(!white(1.0, 4097.0, 1.0, 64 * 4097));
        for wrong in [f64::NAN, f64::INFINITY, -1.0, 0.0, 1e300] {
            assert!(!white(wrong, 1.0, 1.0, 64));
            assert!(!white(1.0, wrong, 1.0, 64));
            assert!(!white(1.0, 1.0, wrong, 64));
        }
    }

    #[test]
    fn a_wrong_buffer_list_or_glyph_is_refused() {
        for (length, expected) in [(256, true), (255, false), (257, false), (0, false)] {
            assert_eq!(white(4.0, 4.0, 1.0, length), expected);
        }
        let head = [4.0, 4.0, 1.0, 0.0, 0.0, 0.0, 1.0];
        let pattern = [
            2.0, 2.0, 4.0, 4.0, 0.0, 0.0, 4.0, 4.0, 1.0, 1.0, 1.0, 0.6, 0.8,
        ];
        let mut list = [
            &head[..],
            &pattern,
            &[1.0, 1.0, 2.0, 2.0].repeat(MAX_FRAMES),
        ]
        .concat();
        let drawn = |list: &[f64], length, glyph| {
            draw(list, &vec![255; length], glyph, &mut [0; 256]).is_some()
        };
        assert!(drawn(&list, 4, [2, 2]));
        assert!(!drawn(&list, 3, [2, 2]));
        assert!(!drawn(&list, 513, [513, 1]));
        for length in 0..20 {
            assert!(!drawn(&list[..length], 4, [2, 2]));
        }
        assert!(!drawn(&list[..list.len() - 1], 4, [2, 2]));
        list.extend([1.0; 4]);
        assert!(!drawn(&list, 4, [2, 2]));
    }
}
