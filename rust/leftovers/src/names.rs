pub const SESSION: &str = "telegram-session-";
pub const ARCHIVE: &str = "tg_temp_archive_";
pub const QUEUED: &str = ".queued";

const LINE_ENDS: [char; 7] = ['\n', '\u{b}', '\u{c}', '\r', '\u{85}', '\u{2028}', '\u{2029}'];

fn whole(name: &str) -> &str {
    if cfg!(target_vendor = "apple") {
        return name;
    }
    name.strip_suffix("\r\n").or_else(|| name.strip_suffix(LINE_ENDS)).unwrap_or(name)
}

pub fn is_temporary(name: &str) -> bool {
    let name = whole(name);
    let after = |start| name.strip_prefix(start);
    let digits_then = |start, end| after(start).and_then(digits) == Some(end);
    let uuid_then = |start, ends: &[&str]| after(start).and_then(uuid).is_some_and(|rest| ends.contains(&rest));
    let picture = after("tg_image_").and_then(digits).and_then(|rest| rest.strip_prefix('.'));
    picture.is_some_and(|end| !end.is_empty() && end.bytes().all(|byte| byte.is_ascii_alphanumeric()))
        || uuid_then("tg_image_", &[".jpeg", ".tiff"])
        || digits_then("tg_avatar_", ".jpg")
        || is_preview(name)
        || after("tg_preview_placeholder_")
            .and_then(|rest| rest.strip_suffix(".png"))
            .is_some_and(|middle| !middle.is_empty() && !middle.contains(LINE_ENDS))
        || uuid_then("loom-image-", &[".png"])
        || uuid_then("telegram_event_", &[".ics"])
        || uuid_then("voice_trim_", &[".ogg"])
        || uuid_then("voice_trim_source_", &[".ogg"])
        || uuid_then("avatar_", &[".mp4", ".jpg"])
        || uuid_then("tgs_", &[".mp4", ".jpg"])
        || uuid_then("edited_", &[".mp4"])
        || uuid_then("edited_video_", &[".mp4"])
        || digits_then("edited_video_", ".mp4")
        || digits_then("edited_video_stream_", ".mp4")
        || digits_then("ios_scan_", ".pdf")
        || after("subject_sticker_").and_then(signed_digits) == Some(".webp")
        || after(ARCHIVE).and_then(digits).and_then(|rest| rest.strip_prefix('_')).and_then(digits) == Some("")
}

pub fn is_archive(name: &str) -> bool {
    let rest = whole(name).strip_prefix(ARCHIVE).and_then(digits);
    rest == Some("") || rest.and_then(|rest| rest.strip_prefix('_')).and_then(digits) == Some("")
}

pub fn is_session(name: &str) -> bool {
    name.starts_with(SESSION) && name.len() == SESSION.len() + 6
}

fn is_preview(name: &str) -> bool {
    name.strip_prefix("tg_preview_")
        .and_then(signed_digits)
        .and_then(|rest| rest.strip_prefix('_'))
        .and_then(digits)
        .and_then(|rest| rest.strip_prefix('.'))
        .is_some_and(|end| !end.contains('.'))
}

fn digits(text: &str) -> Option<&str> {
    let rest = text.trim_start_matches(|letter: char| letter.is_ascii_digit());
    (rest.len() < text.len()).then_some(rest)
}

fn signed_digits(text: &str) -> Option<&str> {
    digits(text.strip_prefix('-').unwrap_or(text))
}

fn uuid(text: &str) -> Option<&str> {
    let (id, rest) = text.split_at_checked(36)?;
    let is_id = id.bytes().enumerate().all(|(place, byte)| match place {
        8 | 13 | 18 | 23 => byte == b'-',
        _ => matches!(byte, b'0'..=b'9' | b'A'..=b'F'),
    });
    is_id.then_some(rest)
}
