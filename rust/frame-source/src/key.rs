use crate::limits::{
    MAXIMUM_COLORS, MAXIMUM_KEY_COLOR_NAME_BYTES, MAXIMUM_KEY_COLOR_PAIRS, MAXIMUM_KEY_PATH_LENGTH,
};
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum SourceKind {
    Lottie = 0,
    VideoWebm = 1,
}

impl SourceKind {
    pub fn from_raw(raw: u8) -> Option<Self> {
        match raw {
            0 => Some(Self::Lottie),
            1 => Some(Self::VideoWebm),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ColorValue {
    pub key_path: String,
    pub red: f64,
    pub green: f64,
    pub blue: f64,
}

fn clean_channel(value: f64) -> Option<f64> {
    if !value.is_finite() {
        return None;
    }
    let clamped = value.clamp(0.0, 1.0);
    Some(if clamped == 0.0 { 0.0 } else { clamped })
}

impl ColorValue {
    pub fn new(key_path: String, red: f64, green: f64, blue: f64) -> Option<Self> {
        if key_path.is_empty() || key_path.len() > MAXIMUM_KEY_PATH_LENGTH {
            return None;
        }
        Some(Self {
            key_path,
            red: clean_channel(red)?,
            green: clean_channel(green)?,
            blue: clean_channel(blue)?,
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Descriptor {
    pub kind: SourceKind,
    pub content_id: String,
    pub tintable: bool,
    pub fitz_modifier: Option<i32>,
    pub color: Option<[f64; 3]>,
    pub key_path_colors: Vec<ColorValue>,
    pub mirror: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CanonicalDescriptor {
    pub kind: SourceKind,
    pub content_id: String,
    pub tintable: bool,
    pub fitz_modifier: Option<i32>,
    pub color: Option<[f64; 3]>,
    pub key_path_colors: Vec<ColorValue>,
    pub mirror: bool,
}

impl Descriptor {
    pub fn canonicalize(&self) -> Option<CanonicalDescriptor> {
        self.with_override_colors(&[])
    }

    pub fn with_override_colors(&self, overrides: &[ColorValue]) -> Option<CanonicalDescriptor> {
        if self.content_id.is_empty() {
            return None;
        }
        if let Some(fitz) = self.fitz_modifier
            && !(0..=4).contains(&fitz)
        {
            return None;
        }
        let color = match self.color {
            Some([r, g, b]) => Some([clean_channel(r)?, clean_channel(g)?, clean_channel(b)?]),
            None => None,
        };
        let mut by_path: BTreeMap<String, [f64; 3]> = BTreeMap::new();
        for entry in self.key_path_colors.iter().chain(overrides.iter()) {
            let clean = ColorValue::new(entry.key_path.clone(), entry.red, entry.green, entry.blue)?;
            by_path.insert(clean.key_path, [clean.red, clean.green, clean.blue]);
        }
        if by_path.len() > MAXIMUM_COLORS {
            return None;
        }
        let key_path_colors = by_path
            .into_iter()
            .map(|(key_path, [red, green, blue])| ColorValue { key_path, red, green, blue })
            .collect();
        Some(CanonicalDescriptor {
            kind: self.kind,
            content_id: self.content_id.clone(),
            tintable: self.tintable,
            fitz_modifier: self.fitz_modifier,
            color,
            key_path_colors,
            mirror: self.mirror,
        })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct ParsedNamedKey {
    pub prefix: String,
    pub name: String,
    pub key_path_colors: Vec<ColorValue>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NamedKeyError {
    NotNamed,
    InvalidSyntax,
}

fn is_forbidden_name_char(ch: char) -> bool {
    ch.is_control() || matches!(ch, ':' | ',' | '[' | ']' | '=')
}

fn parse_hex_byte(pair: &str) -> Option<u8> {
    if !pair.is_ascii() || pair.len() != 2 {
        return None;
    }
    u8::from_str_radix(pair, 16).ok()
}

fn parse_hex_color(hex: &str) -> Option<[f64; 3]> {
    if !hex.is_ascii() || (hex.len() != 6 && hex.len() != 8) {
        return None;
    }
    let r = parse_hex_byte(&hex[0..2])?;
    let g = parse_hex_byte(&hex[2..4])?;
    let b = parse_hex_byte(&hex[4..6])?;
    if hex.len() == 8 {
        let _ = parse_hex_byte(&hex[6..8])?;
    }
    Some([f64::from(r) / 255.0, f64::from(g) / 255.0, f64::from(b) / 255.0])
}

pub fn parse_named_key(raw: &str) -> Result<ParsedNamedKey, NamedKeyError> {
    let has_open = raw.contains('[');
    let has_close = raw.contains(']');
    let (base, key_path_colors) = if has_open || has_close {
        if !has_open || !raw.ends_with(']') {
            return Err(NamedKeyError::InvalidSyntax);
        }
        let open_idx = raw.find('[').ok_or(NamedKeyError::InvalidSyntax)?;
        let base = &raw[..open_idx];
        let inside = &raw[open_idx + 1..raw.len() - 1];
        if inside.is_empty() || inside.contains('[') || inside.contains(']') {
            return Err(NamedKeyError::InvalidSyntax);
        }
        let mut colors = Vec::new();
        for pair in inside.split(',') {
            if pair.is_empty() || colors.len() >= MAXIMUM_KEY_COLOR_PAIRS {
                return Err(NamedKeyError::InvalidSyntax);
            }
            let (path, hex) = pair.split_once('=').ok_or(NamedKeyError::InvalidSyntax)?;
            if path.is_empty()
                || path.len() > MAXIMUM_KEY_COLOR_NAME_BYTES
                || path.chars().any(is_forbidden_name_char)
                || hex.contains('=')
            {
                return Err(NamedKeyError::InvalidSyntax);
            }
            let [red, green, blue] = parse_hex_color(hex).ok_or(NamedKeyError::InvalidSyntax)?;
            let color = ColorValue::new(path.to_owned(), red, green, blue).ok_or(NamedKeyError::InvalidSyntax)?;
            colors.push(color);
        }
        (base, colors)
    } else {
        (raw, Vec::new())
    };
    let had_brackets = has_open || has_close;
    let Some((prefix, name)) = base.split_once('.') else {
        return Err(if had_brackets { NamedKeyError::InvalidSyntax } else { NamedKeyError::NotNamed });
    };
    if prefix.is_empty()
        || name.is_empty()
        || prefix.chars().any(is_forbidden_name_char)
        || name.chars().any(is_forbidden_name_char)
    {
        return Err(NamedKeyError::InvalidSyntax);
    }
    Ok(ParsedNamedKey {
        prefix: prefix.to_owned(),
        name: name.to_owned(),
        key_path_colors,
    })
}

pub fn derive_key(descriptor: &Descriptor) -> Option<String> {
    let canonical = descriptor.canonicalize()?;
    Some(key_for_canonical(&canonical))
}

pub(crate) fn key_for_canonical(canonical: &CanonicalDescriptor) -> String {
    let mut payload = Vec::with_capacity(64 + canonical.content_id.len());
    payload.extend_from_slice(b"fs1");
    payload.push(canonical.kind as u8);
    put_bytes(&mut payload, canonical.content_id.as_bytes());
    payload.push(u8::from(canonical.tintable));
    payload.push(u8::from(canonical.mirror));
    match canonical.fitz_modifier {
        Some(fitz) => {
            payload.push(1);
            payload.extend_from_slice(&fitz.to_le_bytes());
        }
        None => payload.push(0),
    }
    match canonical.color {
        Some(rgb) => {
            payload.push(1);
            for channel in rgb {
                payload.extend_from_slice(&channel.to_bits().to_le_bytes());
            }
        }
        None => payload.push(0),
    }
    payload.extend_from_slice(&(canonical.key_path_colors.len() as u32).to_le_bytes());
    for entry in &canonical.key_path_colors {
        put_bytes(&mut payload, entry.key_path.as_bytes());
        for channel in [entry.red, entry.green, entry.blue] {
            payload.extend_from_slice(&channel.to_bits().to_le_bytes());
        }
    }
    let digest = sha256(&payload);
    let mut out = String::with_capacity(35);
    out.push_str("fs_");
    push_hex(&mut out, &digest[..16]);
    out
}

pub fn content_id_for_bytes(bytes: &[u8]) -> String {
    let digest = sha256(bytes);
    let mut out = String::with_capacity(71);
    out.push_str("sha256/");
    push_hex(&mut out, &digest);
    out
}

fn put_bytes(out: &mut Vec<u8>, bytes: &[u8]) {
    out.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    out.extend_from_slice(bytes);
}

fn push_hex(out: &mut String, bytes: &[u8]) {
    const DIGITS: &[u8; 16] = b"0123456789abcdef";
    for &byte in bytes {
        out.push(DIGITS[(byte >> 4) as usize] as char);
        out.push(DIGITS[(byte & 0x0f) as usize] as char);
    }
}

const SHA256_K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

pub fn sha256(data: &[u8]) -> [u8; 32] {
    let mut state: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    let bit_len = (data.len() as u64).wrapping_mul(8);
    let mut chunks = data.chunks_exact(64);
    for chunk in &mut chunks {
        compress(&mut state, chunk);
    }
    let rem = chunks.remainder();
    let mut tail = [0u8; 128];
    tail[..rem.len()].copy_from_slice(rem);
    tail[rem.len()] = 0x80;
    let total = if rem.len() + 9 <= 64 { 64 } else { 128 };
    tail[total - 8..total].copy_from_slice(&bit_len.to_be_bytes());
    compress(&mut state, &tail[..64]);
    if total == 128 {
        compress(&mut state, &tail[64..128]);
    }
    let mut out = [0u8; 32];
    for (index, word) in state.iter().enumerate() {
        out[index * 4..(index + 1) * 4].copy_from_slice(&word.to_be_bytes());
    }
    out
}

fn compress(state: &mut [u32; 8], block: &[u8]) {
    let mut w = [0u32; 64];
    for i in 0..16 {
        let base = i * 4;
        w[i] = u32::from_be_bytes([block[base], block[base + 1], block[base + 2], block[base + 3]]);
    }
    for i in 16..64 {
        let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
        let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16].wrapping_add(s0).wrapping_add(w[i - 7]).wrapping_add(s1);
    }
    let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut h] = *state;
    for i in 0..64 {
        let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
        let ch = (e & f) ^ ((!e) & g);
        let t1 = h.wrapping_add(s1).wrapping_add(ch).wrapping_add(SHA256_K[i]).wrapping_add(w[i]);
        let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
        let maj = (a & b) ^ (a & c) ^ (b & c);
        let t2 = s0.wrapping_add(maj);
        h = g;
        g = f;
        f = e;
        e = d.wrapping_add(t1);
        d = c;
        c = b;
        b = a;
        a = t1.wrapping_add(t2);
    }
    for (slot, delta) in state.iter_mut().zip([a, b, c, d, e, f, g, h]) {
        *slot = slot.wrapping_add(delta);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(bytes: &[u8]) -> String {
        let mut s = String::new();
        push_hex(&mut s, bytes);
        s
    }

    #[test]
    fn sha256_matches_standard_vectors() {
        assert_eq!(
            hex(&sha256(b"")),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
        assert_eq!(
            hex(&sha256(b"abc")),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
        assert_eq!(
            hex(&sha256(b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")),
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
        );
    }

    #[test]
    fn keys_have_no_colons_and_depend_only_on_drawing_inputs() {
        let base = Descriptor {
            kind: SourceKind::Lottie,
            content_id: "bundle/login:airplane".into(),
            tintable: false,
            fitz_modifier: Some(2),
            color: Some([-0.0, 0.5, 2.0]),
            key_path_colors: vec![
                ColorValue::new("b.**".into(), 0.1, 0.2, 0.3).unwrap(),
                ColorValue::new("a.**".into(), 0.4, 0.5, 0.6).unwrap(),
            ],
            mirror: false,
        };
        let reordered = Descriptor {
            color: Some([0.0, 0.5, 1.0]),
            key_path_colors: vec![
                ColorValue::new("a.**".into(), 0.9, 0.9, 0.9).unwrap(),
                ColorValue::new("a.**".into(), 0.4, 0.5, 0.6).unwrap(),
                ColorValue::new("b.**".into(), 0.1, 0.2, 0.3).unwrap(),
            ],
            ..base.clone()
        };
        let k1 = derive_key(&base).unwrap();
        let k2 = derive_key(&reordered).unwrap();
        assert_eq!(k1, k2);
        assert!(!k1.contains(':'));
        assert!(k1.starts_with("fs_"));

        let diff_fitz = Descriptor { fitz_modifier: Some(3), ..base.clone() };
        let diff_tint = Descriptor { tintable: true, ..base.clone() };
        let diff_mirror = Descriptor { mirror: true, ..base.clone() };
        let diff_kind = Descriptor { kind: SourceKind::VideoWebm, ..base.clone() };
        assert_ne!(k1, derive_key(&diff_fitz).unwrap());
        assert_ne!(k1, derive_key(&diff_tint).unwrap());
        assert_ne!(k1, derive_key(&diff_mirror).unwrap());
        assert_ne!(k1, derive_key(&diff_kind).unwrap());

        assert_eq!(
            derive_key(&Descriptor { content_id: String::new(), ..base.clone() }),
            None
        );
        assert_eq!(
            derive_key(&Descriptor { fitz_modifier: Some(5), ..base.clone() }),
            None
        );
        assert_eq!(
            derive_key(&Descriptor { color: Some([f64::NAN, 0.0, 0.0]), ..base }),
            None
        );
    }

    #[test]
    fn named_key_parses_prefix_name_and_bracket_colors() {
        let plain = parse_named_key("app.duck_empty").unwrap();
        assert_eq!(plain.prefix, "app");
        assert_eq!(plain.name, "duck_empty");
        assert!(plain.key_path_colors.is_empty());

        let cyrillic = parse_named_key("app.device_safari[Com 2.Com 2.Заливка 1=0079FF]").unwrap();
        assert_eq!(cyrillic.prefix, "app");
        assert_eq!(cyrillic.name, "device_safari");
        assert_eq!(cyrillic.key_path_colors.len(), 1);
        assert_eq!(cyrillic.key_path_colors[0].key_path, "Com 2.Com 2.Заливка 1");
        assert!((cyrillic.key_path_colors[0].red - 0.0).abs() < 1e-9);
        assert!((cyrillic.key_path_colors[0].green - 0x79 as f64 / 255.0).abs() < 1e-9);
        assert!((cyrillic.key_path_colors[0].blue - 1.0).abs() < 1e-9);

        let multi = parse_named_key("app.sub.icon[Layer-1.Fill 1=ff0080,Layer-2=112233cc]").unwrap();
        assert_eq!(multi.prefix, "app");
        assert_eq!(multi.name, "sub.icon");
        assert_eq!(multi.key_path_colors.len(), 2);
        assert!((multi.key_path_colors[1].red - 0x11 as f64 / 255.0).abs() < 1e-9);
        assert!((multi.key_path_colors[1].green - 0x22 as f64 / 255.0).abs() < 1e-9);
        assert!((multi.key_path_colors[1].blue - 0x33 as f64 / 255.0).abs() < 1e-9);

        let max_pairs: String = (0..MAXIMUM_KEY_COLOR_PAIRS)
            .map(|i| format!("p{i}=0079FF"))
            .collect::<Vec<_>>()
            .join(",");
        assert_eq!(
            parse_named_key(&format!("app.ok[{max_pairs}]")).unwrap().key_path_colors.len(),
            MAXIMUM_KEY_COLOR_PAIRS
        );
        let too_many = format!("app.bad[{max_pairs},extra=0079FF]");
        assert_eq!(parse_named_key(&too_many), Err(NamedKeyError::InvalidSyntax));

        let max_name = "a".repeat(MAXIMUM_KEY_COLOR_NAME_BYTES);
        assert!(parse_named_key(&format!("app.ok[{max_name}=0079FF]")).is_ok());
        let too_long = "a".repeat(MAXIMUM_KEY_COLOR_NAME_BYTES + 1);
        assert_eq!(
            parse_named_key(&format!("app.bad[{too_long}=0079FF]")),
            Err(NamedKeyError::InvalidSyntax)
        );

        let cyr_ok = "я".repeat(MAXIMUM_KEY_COLOR_NAME_BYTES / 2);
        assert!(parse_named_key(&format!("app.ok[{cyr_ok}=0079FF]")).is_ok());
        let cyr_bad = format!("{cyr_ok}a");
        assert_eq!(
            parse_named_key(&format!("app.bad[{cyr_bad}=0079FF]")),
            Err(NamedKeyError::InvalidSyntax)
        );

        assert_eq!(parse_named_key("fs_deadbeef"), Err(NamedKeyError::NotNamed));
        for bad in [
            "app.x[a=0079FF",
            "app.x]a=0079FF]",
            "app.x[a=0079FF]tail",
            "app.x[[a=0079FF]]",
            "app.x[]",
            "app.x[a=0079FF,]",
            "app.x[,a=0079FF]",
            "app.x[a,b=0079FF]",
            "app.x[a=b=0079FF]",
            "app.x[a:b=0079FF]",
            "app.x[=0079FF]",
            "app.x[a=#0079FF]",
            "app.x[a=0079F]",
            "app.x[a=0079FFF]",
            "app.x[a=0079FF0011]",
            "app.x[a=GGGGGG]",
            "app[a=0079FF]",
            ".duck",
            "app.",
            "app:x.duck",
            "app.du:ck",
        ] {
            assert_eq!(parse_named_key(bad), Err(NamedKeyError::InvalidSyntax), "{bad}");
        }
    }
}
