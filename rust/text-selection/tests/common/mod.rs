use std::ops::Range;
use telegram_text_selection::*;

fn range(s: &str) -> Range<usize> {
    let (a, b) = s.split_once(':').unwrap();
    a.parse().unwrap()..b.parse().unwrap()
}

fn pair(r: Range<usize>) -> String {
    format!("{}:{}", r.start, r.end)
}
fn rect(r: Rect) -> String {
    format!("{},{},{},{}", r.x.to_bits(), r.y.to_bits(), r.width.to_bits(), r.height.to_bits())
}

fn units(args: &[&str]) -> String {
    let codes: Vec<u32> = args[0].split(',').map(|s| s.parse().unwrap()).collect();
    let text: Vec<u16> = codes.iter().map(|&c| c as u16).collect();
    let alpha = |c| codes.contains(&(65536 + u32::from(c)));
    let at = args[1].parse().unwrap();
    let link = range(args[2]);
    let quote = range(args[3]);
    let block = |i| quote.contains(&i).then(|| quote.clone());
    let click = |i| Some(i..i + 1);
    let r = range(args[4]);
    let anchor = args[5].parse().unwrap();
    let by = Granularity::clicks(args[6].parse().unwrap());
    let word = word(&text, at, link.contains(&at).then_some(link), block, alpha).unwrap();
    let paragraph = paragraph(&text, at, block(at)).unwrap();
    let one = unit(&text, by, at as isize, block, click).unwrap().unwrap();
    let all = extended(&text, Some(r), by, Some(anchor), block, click).unwrap().unwrap();
    [word, paragraph, one, all].map(pair).join(" ")
}

fn geometry(args: &[&str]) -> String {
    let count = args[0].parse::<usize>().unwrap();
    let width = args[1].parse::<usize>().unwrap();
    let rtl = args[2].parse::<usize>().unwrap();
    let h = args[3].parse::<f64>().unwrap();
    let p = |i: usize| Point { x: args[i].parse().unwrap(), y: args[i + 1].parse().unwrap() };
    let (a, b, r) = (p(4), p(6), range(args[8]));
    let lines: Vec<_> = (0..count)
        .map(|i| Line {
            origin: Point { x: 5.0 + i as f64, y: h + i as f64 * (h + 4.0) },
            range: i * width..(i + 1) * width,
            width: 10.0 * width as f64,
            metrics_width: 10.0 * width as f64 + 1.0,
            descent: 2.5,
            leading: 0.25,
        })
        .collect();
    let layout = Layout::new(&lines, h, count * width).unwrap();
    let at = |i: usize, p: Point| {
        let k = ((p.x / 10.0).round() as usize).min(width);
        (i * width + if i % 2 == rtl { width - k } else { k }) as isize
    };
    let offset = |i: usize, pos: usize| {
        let k = pos.saturating_sub(i * width).min(width);
        Some((if i % 2 == rtl { width - k } else { k }) as f64 * 10.0)
    };
    let line = layout.line_index(a.y).unwrap();
    let hit = layout.hit(a, at).map_or(-1, |(i, _)| i as isize);
    let ch = layout.character_index(a, line, at).map_or(-1, |i| i as isize);
    let pens: Vec<_> = lines.iter().map(|l| l.origin.x + 3.0).collect();
    let selected =
        layout.selected(a, b, (args[9] == "1").then_some(&pens), at).unwrap().map(pair).unwrap_or("-".into());
    let frame = layout.frame(r.clone(), offset).unwrap().map(rect).unwrap_or("-".into());
    let part = rect(layout.rect(r.clone(), line, offset).unwrap());
    let rectangles = layout.selection_rects(r, offset).unwrap().into_iter().map(rect).collect::<Vec<_>>();
    let highlights = if rectangles.is_empty() { "-".into() } else { rectangles.join("/") };
    format!("{line} {hit} {ch} {selected} {frame} {part} {highlights}")
}

fn tokens(args: &[&str]) -> String {
    let start = args[0].parse::<usize>().unwrap();
    let last = start + 12 + args[1].parse::<usize>().unwrap();
    let mut length = last + 11;
    let known =
        tokens::known(&[start..start + 11, last..last + 11], length, |r| r.start == last || args[2] != "2").unwrap();
    for (r, new) in tokens::expansions(&known, |r| (r.start == last || args[2] == "1").then_some(5)) {
        length = length - r.len() + new;
    }
    format!("{} {length}", known.into_iter().map(pair).collect::<Vec<_>>().join(","))
}

pub fn answer(line: &str) -> String {
    let args: Vec<_> = line.split_whitespace().collect();
    match args[0] {
        "c" => handlers(&args[1..]),
        "u" => units(&args[1..]),
        "l" => geometry(&args[1..]),
        "t" => tokens(&args[1..]),
        "y" => {
            let lines = [0, 1].map(|i| Line {
                origin: Point { x: i as f64, y: i as f64 * 15.0 },
                range: i..i + 1,
                width: 10.0,
                metrics_width: 11.0,
                descent: 2.5,
                leading: 0.25,
            });
            Layout::new(&lines, 12.0, 2)
                .unwrap()
                .line_index(f64::from_bits(args[1].parse().unwrap()))
                .unwrap()
                .to_string()
        }
        _ => panic!("unknown fixture"),
    }
}

fn handlers(args: &[&str]) -> String {
    use tokens::Clipboard::*;
    let r = range(args[0]);
    let old = args[1].parse().unwrap();
    let delegate = args[2] == "true";
    let accepted = args[3] == "true";
    let list: Vec<_> = args[4].split(',').filter(|&r| r != "-").map(range).collect();
    let edit = tokens::adjust(r.clone(), None, &list);
    let selected = tokens::adjust(r.clone(), Some(old), &list);
    let copy = match tokens::clipboard(Some(r.clone()), &list, false, delegate) {
        CopyAttributed => {
            if tokens::copy_result(false, accepted) == Native {
                "an"
            } else {
                "a"
            }
        }
        CopyExpanded => {
            if tokens::copy_result(true, accepted) == Plain {
                "ep"
            } else {
                "e"
            }
        }
        Native => "n",
        _ => unreachable!(),
    };
    let cut = if tokens::clipboard(Some(r), &list, true, false) == CopyThenDelete { "cd" } else { "n" };
    format!("{} {} {copy} {cut}", pair(edit), pair(selected))
}
