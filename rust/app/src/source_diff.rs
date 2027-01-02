use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_source_diff::unified_ordered;

loom_bridge::border! {
    answer telegram_source_diff_unified = unified;
}

fn read_u32(rest: &mut &[u8]) -> Option<usize> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    usize::try_from(u32::from_le_bytes(*head)).ok()
}

fn read_bytes<'a>(rest: &mut &'a [u8]) -> Option<&'a [u8]> {
    let len = read_u32(rest)?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    Some(head)
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    std::str::from_utf8(read_bytes(rest)?).ok()
}

pub fn unified(_: u64, mut input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let count = read_u32(&mut input)?;
        if count > input.len() / 5 {
            return None;
        }
        let mut entries = Vec::with_capacity(count);
        for _ in 0..count {
            let path = read_str(&mut input)?;
            let (&flags, tail) = input.split_first()?;
            input = tail;
            if flags & !3 != 0 {
                return None;
            }
            let before = if flags & 1 != 0 {
                Some(read_bytes(&mut input)?)
            } else {
                None
            };
            let after = if flags & 2 != 0 {
                Some(read_bytes(&mut input)?)
            } else {
                None
            };
            entries.push((path, before, after));
        }
        input.is_empty().then(|| unified_ordered(entries).into_bytes())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        answer.state == 0
    }

    fn bytes_of(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        let id: u64 = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        let kept = loom_bridge::find::<Vec<u8>>(id)?;
        Some((*kept).clone())
    }

    fn pack_str(out: &mut Vec<u8>, s: &str) {
        out.extend_from_slice(&(s.len() as u32).to_le_bytes());
        out.extend_from_slice(s.as_bytes());
    }

    #[test]
    fn truncated_and_invalid_inputs_are_refused() {
        assert!(!is_done(unified(0, &[])));
        assert!(!is_done(unified(0, &[0xFF, 0xFF, 0xFF, 0xFF])));
        assert!(!is_done(unified(0, &[0, 0, 0, 0, 1])));
        let mut bad_flags = 1u32.to_le_bytes().to_vec();
        pack_str(&mut bad_flags, "a.loom");
        bad_flags.push(4);
        assert!(!is_done(unified(0, &bad_flags)));
        let mut bad_utf8 = 1u32.to_le_bytes().to_vec();
        bad_utf8.extend_from_slice(&1u32.to_le_bytes());
        bad_utf8.push(0xFF);
        bad_utf8.push(0);
        assert!(!is_done(unified(0, &bad_utf8)));
    }

    #[test]
    fn unified_round_trip() {
        let mut packet = 1u32.to_le_bytes().to_vec();
        pack_str(&mut packet, "documents/main.loom");
        packet.push(3);
        pack_str(&mut packet, "a\nb\n");
        pack_str(&mut packet, "a\nB\n");
        let answer = bytes_of(unified(0, &packet)).unwrap();
        let text = String::from_utf8(answer).unwrap();
        assert!(text.contains("-b\n+B"));
    }
}
