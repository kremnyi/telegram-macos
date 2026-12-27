mod common;

#[test]
fn recorded() {
    for line in include_str!("swift.txt").lines() {
        let (input, expected) = line.split_once(" | ").unwrap();
        assert_eq!(common::answer(input), expected, "{input}");
    }
}

use telegram_text_selection::*;

#[test]
fn words_follow_utf16_units() {
    let text: Vec<_> = "x 👩‍💻 y".encode_utf16().collect();
    let no_quote = |_| None;
    assert_eq!(word(&text, 2, None, no_quote, |_| false), Ok(2..4));
    assert_eq!(word(&text, 4, None, no_quote, |_| false), Ok(4..5));
    assert_eq!(word(&text, 2, Some(0..5), |_| Some(2..7), |_| false), Ok(0..5));
    assert_eq!(word(&text, 2, None, |_| Some(2..7), |_| false), Ok(2..7));
    assert_eq!(word(&[], 0, None, no_quote, |_| false), Err(Refusal::Index));
    assert_eq!(unit(&text, Granularity::Word, 3, no_quote, |_| Some(2..7)), Ok(Some(2..7)));
}

#[test]
fn selection_includes_the_anchor() {
    let text: Vec<_> = "one\ntwo words\nthree".encode_utf16().collect();
    assert_eq!(paragraph(&text, 6, Some(4..13)), Ok(4..14));
    let by = Granularity::Paragraph;
    assert_eq!(extended(&text, Some(5..7), by, Some(1), |_| None, |_| None), Ok(Some(0..13)));
    assert_eq!(extended(&text, None, by, Some(15), |_| None, |_| None), Ok(Some(14..19)));
    assert_eq!(extended(&text, None, by, None, |_| None, |_| None), Ok(None));
}

#[test]
fn caret_and_edit_order() {
    let t = [40..60, 20..42, 5..30];
    assert_eq!(tokens::adjust(28..31, None, &t), 5..60);
    assert_eq!(tokens::adjust(22..22, Some(23), &t), 20..20);
    assert_eq!(tokens::adjust(22..22, None, &t), 60..60);
    assert_eq!(tokens::adjust(16..16, Some(16), &[5..27, 40..60]), 5..5);
    assert_eq!(tokens::adjust(17..17, Some(17), &[5..27, 40..60]), 27..27);
}

#[test]
fn expansion_uses_original_ranges() {
    let known = tokens::known(&[2..13, 14..25, 26..37], 38, |r| r.start != 14).unwrap();
    let edits = tokens::expansions(&known, |r| Some(r.start)).collect::<Vec<_>>();
    assert_eq!(edits, [(26..37, 26), (2..13, 2)]);
    assert_eq!(tokens::known(&[0..4, 3..8], 8, |_| true), Err(Refusal::Range));
    assert_eq!(tokens::clipboard(Some(13..26), &known, false, true), tokens::Clipboard::CopyAttributed);
    assert_eq!(tokens::clipboard(Some(12..14), &known, true, false), tokens::Clipboard::CopyThenDelete);
}

#[test]
fn lines_keep_separate_widths() {
    let line = Line {
        range: 0..3,
        origin: Point { x: 5.0, y: 10.0 },
        width: 29.0,
        metrics_width: 30.0,
        descent: 2.0,
        leading: 0.0,
    };
    let lines = [line];
    let l = Layout::new(&lines, 10.0, 3).unwrap();
    let p = Point { x: 34.5, y: 1.0 };
    assert_eq!(l.hit(p, |_, _| 3), Some((2, 0)));
    assert_eq!(l.character_index(p, 0, |_, _| 3), None);
    assert_eq!(l.hit_in_line(p, 0, 35.0, |_, _| 3), None);
    assert_eq!(l.selected(p, p, Some(&[]), |_, _| 0), Err(Refusal::Line));
    assert_eq!(l.selected(p, p, None, |_, _| -1), Err(Refusal::Index));
    assert_eq!(l.frame(0..2, |_, _| None), Err(Refusal::Offset));
    assert_eq!(l.selection_rects(0..3, |_, i| Some([0.0, 10.0, 20.0, 0.0][i])).unwrap()[0].width, 20.0);
    assert_eq!(Layout::new(&[], 10.0, 0).unwrap().line_index(0.0), None);
}

#[test]
fn ending_at_a_line_break_keeps_the_caret_rect() {
    let lines = [0, 1].map(|i| Line {
        range: i..i + 1,
        origin: Point { x: 0.0, y: 10.0 * (i + 1) as f64 },
        width: 10.0,
        metrics_width: 10.0,
        descent: 2.0,
        leading: 0.0,
    });
    let layout = Layout::new(&lines, 10.0, 2).unwrap();
    let rects = layout.selection_rects(0..1, |i, pos| Some((pos - i) as f64 * 10.0)).unwrap();
    assert_eq!(rects.len(), 2);
    assert_eq!(rects[1].width, 0.0);
    assert_eq!(layout.frame(0..1, |_, _| Some(f64::NAN)), Err(Refusal::Offset));
}
