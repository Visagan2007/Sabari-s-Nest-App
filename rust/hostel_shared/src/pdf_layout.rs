use std::borrow::Cow;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Arc, Mutex, OnceLock};

use krilla::color::rgb;
use krilla::geom::{PathBuilder, Point, Rect};
use krilla::num::NormalizedF32;
use krilla::paint::{Fill, FillRule, Stroke};
use krilla::surface::Surface;
use krilla::text::{Font, GlyphId, KrillaGlyph};
use krilla::Data;
use rustybuzz::{Direction, UnicodeBuffer};

pub const MAX_FONT_BYTES: usize = 16 * 1024 * 1024;
pub const MAX_HEADER_CHARS: usize = 240;
pub const MAX_CHARS_PER_LINE: usize = 128;
const MAX_FONT_CACHE_ENTRIES: usize = 8;

pub const PAGE_WIDTH: f32 = 595.28; // A4 width (pt)
pub const PAGE_HEIGHT: f32 = 841.89; // A4 height (pt)

pub struct ShapedLine {
    pub text: String,
    pub glyphs: Vec<KrillaGlyph>,
    pub width_pt: f32,
}

pub struct FontBundle<'a> {
    pub regular: Font,
    pub bold: Font,
    pub regular_face: rustybuzz::Face<'a>,
    pub bold_face: rustybuzz::Face<'a>,
    pub regular_upem: f32,
    pub bold_upem: f32,
}

#[derive(Clone)]
enum FontStorage {
    Static(&'static [u8]),
    Owned(Arc<Vec<u8>>),
}

impl FontStorage {
    fn from_cow(bytes: Cow<'static, [u8]>) -> Self {
        match bytes {
            Cow::Borrowed(slice) => Self::Static(slice),
            Cow::Owned(vec) => Self::Owned(Arc::new(vec)),
        }
    }

    fn as_slice(&self) -> &[u8] {
        match self {
            Self::Static(slice) => slice,
            Self::Owned(vec) => vec.as_slice(),
        }
    }

    fn to_krilla_data(&self) -> Data {
        match self {
            Self::Static(slice) => Data::from(*slice),
            Self::Owned(vec) => Data::from(Arc::clone(vec)),
        }
    }
}

struct CachedFontEntry {
    len: usize,
    hash: u64,
    storage: FontStorage,
    font: Font,
}

static FONT_CACHE: OnceLock<Mutex<Vec<CachedFontEntry>>> = OnceLock::new();

fn font_cache() -> &'static Mutex<Vec<CachedFontEntry>> {
    FONT_CACHE.get_or_init(|| Mutex::new(Vec::new()))
}

fn font_fingerprint(bytes: &[u8]) -> (usize, u64) {
    // Sample up to 256 positions across the buffer so lookup avoids scanning
    // multi-megabyte fonts before confirming exact equality on a hash match.
    let len = bytes.len();
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325 ^ (len as u64);
    let step = (len / 256).max(1);
    let mut i = 0usize;
    while i < len {
        hash ^= u64::from(bytes[i]);
        hash = hash.wrapping_mul(0x100_0000_01b3);
        i = i.saturating_add(step);
    }
    if let Some(&last) = bytes.last() {
        hash ^= u64::from(last);
        hash = hash.wrapping_mul(0x100_0000_01b3);
    }
    (len, hash)
}

fn validate_and_parse_font(
    bytes: Cow<'static, [u8]>,
    label: &str,
) -> Result<(FontStorage, Font), String> {
    let slice = bytes.as_ref();
    if slice.is_empty() {
        return Err(format!("{label} font bytes cannot be empty."));
    }
    if slice.len() > MAX_FONT_BYTES {
        return Err(format!(
            "{label} font exceeds maximum size of {MAX_FONT_BYTES} bytes."
        ));
    }

    let (len, hash) = font_fingerprint(slice);
    {
        let mut cache = font_cache()
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some(pos) = cache.iter().position(|entry| {
            entry.len == len && entry.hash == hash && entry.storage.as_slice() == slice
        }) {
            let last = cache.len() - 1;
            if pos != last {
                cache.swap(pos, last);
            }
            let entry = &cache[last];
            return Ok((entry.storage.clone(), entry.font.clone()));
        }
    }

    let storage = FontStorage::from_cow(bytes);
    let cached_slice = storage.as_slice();
    if rustybuzz::Face::from_slice(cached_slice, 0).is_none() {
        return Err(format!(
            "{label} font bytes are not a valid OpenType/TrueType font."
        ));
    }
    // `krilla`'s `FontInfo::new` unwraps certain font header fields on malformed inputs.
    let data = storage.to_krilla_data();
    let parsed = catch_unwind(AssertUnwindSafe(|| Font::new(data, 0)))
        .map_err(|_| format!("{label} font bytes could not be parsed safely."))?
        .ok_or_else(|| format!("{label} font bytes are not a valid OpenType/TrueType font."))?;
    let upem = parsed.units_per_em();
    if !upem.is_finite() || upem <= 0.0 {
        return Err(format!("{label} font has an invalid units-per-em metric."));
    }

    let mut cache = font_cache()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    if let Some(entry) = cache.iter().find(|entry| {
        entry.len == len && entry.hash == hash && entry.storage.as_slice() == cached_slice
    }) {
        return Ok((entry.storage.clone(), entry.font.clone()));
    }
    if cache.len() >= MAX_FONT_CACHE_ENTRIES {
        cache.remove(0);
    }
    cache.push(CachedFontEntry {
        len,
        hash,
        storage: storage.clone(),
        font: parsed.clone(),
    });
    Ok((storage, parsed))
}

/// Validates and parses both OpenType/TrueType font buffers before rendering.
pub fn with_font_bundle<T, F>(
    regular_bytes: impl Into<Cow<'static, [u8]>>,
    bold_bytes: impl Into<Cow<'static, [u8]>>,
    render: F,
) -> Result<T, String>
where
    F: FnOnce(&FontBundle<'_>) -> Result<T, String>,
{
    let (regular_storage, regular) = validate_and_parse_font(regular_bytes.into(), "Regular")?;
    let (bold_storage, bold) = validate_and_parse_font(bold_bytes.into(), "Bold")?;

    let regular_face = rustybuzz::Face::from_slice(regular_storage.as_slice(), 0)
        .ok_or_else(|| "Regular font bytes are not a valid OpenType/TrueType font.".to_string())?;
    let bold_face = rustybuzz::Face::from_slice(bold_storage.as_slice(), 0)
        .ok_or_else(|| "Bold font bytes are not a valid OpenType/TrueType font.".to_string())?;

    let fonts = FontBundle {
        regular_upem: regular.units_per_em(),
        bold_upem: bold.units_per_em(),
        regular,
        bold,
        regular_face,
        bold_face,
    };
    render(&fonts)
}

pub fn solid_fill(color: rgb::Color) -> Fill {
    Fill {
        paint: color.into(),
        opacity: NormalizedF32::ONE,
        rule: FillRule::NonZero,
    }
}

pub fn solid_stroke(color: rgb::Color, width: f32) -> Stroke {
    Stroke {
        paint: color.into(),
        width,
        ..Stroke::default()
    }
}

pub fn sanitize_text_capped(input: &str, max_chars: usize) -> String {
    if max_chars == 0 {
        return String::new();
    }
    let mut out = String::with_capacity(input.len().min(max_chars.saturating_mul(4)));
    let mut prev_cr = false;
    let mut count = 0usize;

    let mut push_capped = |ch: char| -> bool {
        if count >= max_chars {
            out.pop();
            out.push('…');
            return false;
        }
        out.push(ch);
        count += 1;
        true
    };

    for ch in input.chars() {
        if prev_cr {
            prev_cr = false;
            if !push_capped('\n') {
                return out;
            }
            if ch == '\n' {
                continue;
            }
        }
        match ch {
            '\r' => prev_cr = true,
            '\n' => {
                if !push_capped('\n') {
                    return out;
                }
            }
            '\t' => {
                if !push_capped(' ') {
                    return out;
                }
            }
            c if c.is_control() => {}
            c => {
                if !push_capped(c) {
                    return out;
                }
            }
        }
    }
    if prev_cr {
        let _ = push_capped('\n');
    }
    out
}

pub fn sanitize_single_line(input: &str) -> String {
    sanitize_text_capped(input, MAX_HEADER_CHARS).replace('\n', " ")
}

fn floor_char_boundary(text: &str, mut idx: usize) -> usize {
    idx = idx.min(text.len());
    while idx > 0 && !text.is_char_boundary(idx) {
        idx -= 1;
    }
    idx
}

fn ceil_char_boundary(text: &str, mut idx: usize) -> usize {
    idx = idx.min(text.len());
    while idx < text.len() && !text.is_char_boundary(idx) {
        idx += 1;
    }
    idx
}

fn shape_line_with_buffer(
    text: &str,
    face: &rustybuzz::Face<'_>,
    upem: f32,
    font_size: f32,
    mut buffer: UnicodeBuffer,
) -> (ShapedLine, UnicodeBuffer) {
    if text.is_empty() {
        return (
            ShapedLine {
                text: String::new(),
                glyphs: Vec::new(),
                width_pt: 0.0,
            },
            buffer,
        );
    }
    buffer.push_str(text);
    buffer.set_direction(Direction::LeftToRight);
    buffer.guess_segment_properties();
    let output = rustybuzz::shape(face, &[], buffer);
    let positions = output.glyph_positions();
    let infos = output.glyph_infos();
    let mut glyphs = Vec::with_capacity(output.len());
    let mut norm_advance = 0.0f32;

    for i in 0..output.len() {
        let Some(pos) = positions.get(i) else {
            continue;
        };
        let Some(start_info) = infos.get(i) else {
            continue;
        };
        let start = start_info.cluster as usize;
        let mut next_idx = i.checked_add(1);
        while let Some(idx) = next_idx {
            if let Some(info) = infos.get(idx) {
                if info.cluster == start_info.cluster {
                    next_idx = idx.checked_add(1);
                    continue;
                }
            }
            break;
        }
        let end = next_idx
            .and_then(|idx| infos.get(idx))
            .map_or(text.len(), |info| info.cluster as usize)
            .max(start)
            .min(text.len());

        let x_adv = pos.x_advance as f32 / upem;
        let x_off = pos.x_offset as f32 / upem;
        let y_off = pos.y_offset as f32 / upem;
        let y_adv = pos.y_advance as f32 / upem;
        norm_advance += x_adv;
        glyphs.push(KrillaGlyph::new(
            GlyphId::new(start_info.glyph_id),
            x_adv,
            x_off,
            y_off,
            y_adv,
            start..end,
            None,
        ));
    }

    (
        ShapedLine {
            text: text.to_string(),
            glyphs,
            width_pt: norm_advance * font_size,
        },
        output.clear(),
    )
}

pub fn shape_line(text: &str, face: &rustybuzz::Face<'_>, upem: f32, font_size: f32) -> ShapedLine {
    shape_line_with_buffer(text, face, upem, font_size, UnicodeBuffer::new()).0
}

#[derive(Clone, Copy)]
struct ShapeSpec<'a, 'f> {
    face: &'a rustybuzz::Face<'f>,
    upem: f32,
    font_size: f32,
}

fn break_long_token(
    token: &str,
    shaped: ShapedLine,
    max_width: f32,
    spec: ShapeSpec<'_, '_>,
    out: &mut Vec<ShapedLine>,
    mut buffer: UnicodeBuffer,
) -> UnicodeBuffer {
    if shaped.glyphs.is_empty() {
        return buffer;
    }

    // Shape the token once and walk glyph clusters linearly in O(n),
    // enforcing both width and MAX_CHARS_PER_LINE (bounds zero-width runs).
    let mut chunk_start = 0usize;
    let mut chunk_end = 0usize;
    let mut chunk_width_pt = 0.0f32;
    let mut chunk_chars = 0usize;
    let mut has_chunk = false;

    let mut i = 0usize;
    while i < shaped.glyphs.len() {
        let cluster_start = shaped.glyphs[i].text_range.start;
        let mut cluster_end = shaped.glyphs[i].text_range.end;
        let mut cluster_width_pt = shaped.glyphs[i].x_advance * spec.font_size;
        let mut j = i + 1;
        while j < shaped.glyphs.len()
            && (shaped.glyphs[j].text_range.start == cluster_start
                || shaped.glyphs[j].text_range.start < cluster_end)
        {
            cluster_end = cluster_end.max(shaped.glyphs[j].text_range.end);
            cluster_width_pt += shaped.glyphs[j].x_advance * spec.font_size;
            j += 1;
        }
        let safe_start = floor_char_boundary(token, cluster_start);
        let safe_end = ceil_char_boundary(token, cluster_end);
        let cluster_chars = token
            .get(safe_start..safe_end)
            .map_or(0, |s| s.chars().count());

        if has_chunk
            && (chunk_width_pt + cluster_width_pt > max_width
                || chunk_chars + cluster_chars > MAX_CHARS_PER_LINE)
        {
            let slice_end = ceil_char_boundary(token, chunk_end);
            let slice_start = floor_char_boundary(token, chunk_start.min(slice_end));
            if let Some(text_slice) = token.get(slice_start..slice_end) {
                let (line, next_buf) = shape_line_with_buffer(
                    text_slice,
                    spec.face,
                    spec.upem,
                    spec.font_size,
                    buffer,
                );
                buffer = next_buf;
                out.push(line);
            }
            chunk_start = safe_start;
            chunk_end = safe_end;
            chunk_width_pt = cluster_width_pt;
            chunk_chars = cluster_chars;
        } else {
            if !has_chunk {
                chunk_start = safe_start;
                has_chunk = true;
            }
            chunk_end = chunk_end.max(safe_end);
            chunk_width_pt += cluster_width_pt;
            chunk_chars += cluster_chars;
        }
        i = j;
    }

    if has_chunk {
        let slice_end = ceil_char_boundary(token, chunk_end);
        let slice_start = floor_char_boundary(token, chunk_start.min(slice_end));
        if let Some(text_slice) = token.get(slice_start..slice_end) {
            let (line, next_buf) =
                shape_line_with_buffer(text_slice, spec.face, spec.upem, spec.font_size, buffer);
            buffer = next_buf;
            out.push(line);
        }
    }

    buffer
}

pub fn wrap_and_shape(
    text: &str,
    max_width: f32,
    face: &rustybuzz::Face<'_>,
    upem: f32,
    font_size: f32,
) -> Vec<ShapedLine> {
    let safe_max = max_width.max(1.0);
    let spec = ShapeSpec {
        face,
        upem,
        font_size,
    };
    let mut buffer = UnicodeBuffer::new();
    let mut space_w: Option<f32> = None;
    let mut lines = Vec::new();

    for paragraph in text.split('\n') {
        let mut words = paragraph.split_whitespace();
        let Some(first) = words.next() else {
            continue;
        };

        let mut current = String::new();
        let mut current_w = 0.0f32;
        let mut current_chars = 0usize;
        let mut single_word_shaped: Option<ShapedLine> = None;

        for word in std::iter::once(first).chain(words) {
            let word_chars = word.chars().count();
            let (word_shaped, next_buf) =
                shape_line_with_buffer(word, face, upem, font_size, buffer);
            buffer = next_buf;
            let word_w = word_shaped.width_pt;

            if current.is_empty() {
                if word_w <= safe_max && word_chars <= MAX_CHARS_PER_LINE {
                    current.push_str(word);
                    current_w = word_w;
                    current_chars = word_chars;
                    single_word_shaped = Some(word_shaped);
                } else {
                    buffer =
                        break_long_token(word, word_shaped, safe_max, spec, &mut lines, buffer);
                }
                continue;
            }

            let sp_w = match space_w {
                Some(w) => w,
                None => {
                    let (sp, next_buf) = shape_line_with_buffer(" ", face, upem, font_size, buffer);
                    buffer = next_buf;
                    space_w = Some(sp.width_pt);
                    sp.width_pt
                }
            };
            let candidate_w = current_w + sp_w + word_w;
            let candidate_chars = current_chars + 1 + word_chars;
            if candidate_w <= safe_max && candidate_chars <= MAX_CHARS_PER_LINE {
                current.push(' ');
                current.push_str(word);
                current_w = candidate_w;
                current_chars = candidate_chars;
                single_word_shaped = None;
            } else {
                if let Some(single) = single_word_shaped.take() {
                    lines.push(single);
                } else {
                    let (line, next_buf) =
                        shape_line_with_buffer(&current, face, upem, font_size, buffer);
                    buffer = next_buf;
                    lines.push(line);
                }
                current.clear();
                current_w = 0.0;
                current_chars = 0;
                if word_w <= safe_max && word_chars <= MAX_CHARS_PER_LINE {
                    current.push_str(word);
                    current_w = word_w;
                    current_chars = word_chars;
                    single_word_shaped = Some(word_shaped);
                } else {
                    buffer =
                        break_long_token(word, word_shaped, safe_max, spec, &mut lines, buffer);
                }
            }
        }

        if !current.is_empty() {
            if let Some(single) = single_word_shaped.take() {
                lines.push(single);
            } else {
                let (line, next_buf) =
                    shape_line_with_buffer(&current, face, upem, font_size, buffer);
                buffer = next_buf;
                lines.push(line);
            }
        }
    }

    if lines.is_empty() {
        lines.push(ShapedLine {
            text: String::new(),
            glyphs: Vec::new(),
            width_pt: 0.0,
        });
    }
    lines
}

pub fn fill_rect(surface: &mut Surface<'_>, x: f32, y: f32, w: f32, h: f32, color: rgb::Color) {
    let Some(rect) = Rect::from_xywh(x, y, w, h) else {
        return;
    };
    let mut pb = PathBuilder::new();
    pb.push_rect(rect);
    let Some(path) = pb.finish() else {
        return;
    };
    surface.set_stroke(None);
    surface.set_fill(Some(solid_fill(color)));
    surface.draw_path(&path);
}

pub fn draw_line(
    surface: &mut Surface<'_>,
    x1: f32,
    y1: f32,
    x2: f32,
    y2: f32,
    color: rgb::Color,
    width: f32,
) {
    let mut pb = PathBuilder::new();
    pb.move_to(x1, y1);
    pb.line_to(x2, y2);
    let Some(path) = pb.finish() else {
        return;
    };
    surface.set_fill(None);
    surface.set_stroke(Some(solid_stroke(color, width)));
    surface.draw_path(&path);
}

pub fn draw_rounded_box(
    surface: &mut Surface<'_>,
    rect: Rect,
    radius: f32,
    fill_color: Option<rgb::Color>,
    border_color: rgb::Color,
    border_width: f32,
) {
    let (x, y, w, h) = (rect.left(), rect.top(), rect.width(), rect.height());
    let r = radius.min(w * 0.5).min(h * 0.5).max(0.0);
    let k = r * 0.552_284_8;
    let right = x + w;
    let bottom = y + h;

    let mut pb = PathBuilder::new();
    pb.move_to(x + r, y);
    pb.line_to(right - r, y);
    pb.cubic_to(right - r + k, y, right, y + r - k, right, y + r);
    pb.line_to(right, bottom - r);
    pb.cubic_to(
        right,
        bottom - r + k,
        right - r + k,
        bottom,
        right - r,
        bottom,
    );
    pb.line_to(x + r, bottom);
    pb.cubic_to(x + r - k, bottom, x, bottom - r + k, x, bottom - r);
    pb.line_to(x, y + r);
    pb.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
    pb.close();

    let Some(path) = pb.finish() else {
        return;
    };
    surface.set_fill(fill_color.map(solid_fill));
    surface.set_stroke(Some(solid_stroke(border_color, border_width)));
    surface.draw_path(&path);
}

pub fn draw_shaped_line(
    surface: &mut Surface<'_>,
    line: &ShapedLine,
    x: f32,
    baseline_y: f32,
    font: &Font,
    font_size: f32,
    color: rgb::Color,
) {
    if line.glyphs.is_empty() {
        return;
    }
    surface.set_stroke(None);
    surface.set_fill(Some(solid_fill(color)));
    surface.draw_glyphs(
        Point::from_xy(x, baseline_y),
        &line.glyphs,
        font.clone(),
        &line.text,
        font_size,
        false,
    );
}
