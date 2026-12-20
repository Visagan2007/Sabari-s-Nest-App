use std::panic::{catch_unwind, AssertUnwindSafe};

use krilla::color::rgb;
use krilla::geom::{PathBuilder, Point, Rect};
use krilla::num::NormalizedF32;
use krilla::page::PageSettings;
use krilla::paint::{Fill, FillRule, Stroke};
use krilla::surface::Surface;
use krilla::text::{Font, GlyphId, KrillaGlyph};
use krilla::Document;
use rustybuzz::{Direction, UnicodeBuffer};
use serde::Deserialize;

const MAX_REPORT_JSON_BYTES: usize = 16 * 1024 * 1024;
const MAX_FONT_BYTES: usize = 16 * 1024 * 1024;
const MAX_SECTIONS: usize = 120;
const MAX_TOTAL_ROWS: usize = 50_000;
const MAX_HEADER_CHARS: usize = 240;
const MAX_CELL_CHARS: usize = 4_000;
const MAX_CHARS_PER_LINE: usize = 128;

const DEFAULT_TITLE: &str = "Sabari's Nest Hostel";

const PAGE_WIDTH: f32 = 595.28; // A4 width (pt)
const PAGE_HEIGHT: f32 = 841.89; // A4 height (pt)
const MARGIN: f32 = 28.0;
const CONTENT_WIDTH: f32 = PAGE_WIDTH - MARGIN * 2.0;
const CONTENT_BOTTOM: f32 = PAGE_HEIGHT - 42.0;
const FOOTER_BASELINE_Y: f32 = PAGE_HEIGHT - 22.0;

const CELL_PAD_X: f32 = 5.0;
const CELL_PAD_Y: f32 = 4.5;
const HEADER_ROW_HEIGHT: f32 = 22.0;
const BODY_FONT_SIZE: f32 = 8.0;
const BODY_LINE_HEIGHT: f32 = 10.5;
const HEADER_FONT_SIZE: f32 = 8.5;

const TABLE_HEADERS: [&str; 7] = [
    "Room / Bed",
    "Resident",
    "Status",
    "Billed",
    "Paid",
    "Balance",
    "Method / Ref",
];

// Sum = 539.28 pt == CONTENT_WIDTH.
const COL_WIDTHS: [f32; 7] = [66.0, 128.0, 48.0, 64.0, 64.0, 64.0, 105.28];
const COL_RIGHT_ALIGN: [bool; 7] = [false, false, false, true, true, true, false];

#[derive(Deserialize)]
#[serde(untagged)]
enum BulkReportPayload {
    Bundle(BundleReport),
    Single(SingleMonthReport),
}

#[derive(Deserialize)]
struct BundleReport {
    #[serde(default)]
    title: Option<String>,
    #[serde(default)]
    generated_at: Option<String>,
    sections: Vec<LedgerSectionInput>,
}

#[derive(Deserialize)]
struct SingleMonthReport {
    #[serde(default)]
    title: Option<String>,
    month_label: String,
    #[serde(default)]
    generated_at: Option<String>,
    summary: LedgerSummaryInput,
    #[serde(default)]
    rows: Vec<LedgerRowInput>,
}

#[derive(Deserialize)]
struct LedgerSectionInput {
    month_label: String,
    #[serde(default)]
    generated_at: Option<String>,
    summary: LedgerSummaryInput,
    #[serde(default)]
    rows: Vec<LedgerRowInput>,
}

#[derive(Deserialize)]
struct LedgerSummaryInput {
    collected_display: String,
    paid_count: u64,
    pending_display: String,
    pending_count: u64,
    expected_display: String,
    recovery_pct: String,
    residents_count: u64,
    unbilled_count: u64,
}

#[derive(Deserialize)]
struct LedgerRowInput {
    room_bed: String,
    resident: String,
    status: String,
    billed: String,
    paid: String,
    balance: String,
    method_ref: String,
}

struct NormalizedReport {
    title: String,
    sections: Vec<NormalizedSection>,
}

struct NormalizedSection {
    month_label: String,
    generated_at: String,
    summary: LedgerSummaryInput,
    rows: Vec<[String; 7]>,
}

struct ShapedLine {
    text: String,
    glyphs: Vec<KrillaGlyph>,
    width_pt: f32,
}

struct Palette {
    teal_900: rgb::Color,
    teal_800: rgb::Color,
    grey_100: rgb::Color,
    grey_50: rgb::Color,
    grey_300: rgb::Color,
    grey_600: rgb::Color,
    grey_700: rgb::Color,
    ink: rgb::Color,
    white: rgb::Color,
}

impl Palette {
    fn standard() -> Self {
        Self {
            teal_900: rgb::Color::new(0, 77, 64),
            teal_800: rgb::Color::new(0, 105, 92),
            grey_100: rgb::Color::new(245, 245, 245),
            grey_50: rgb::Color::new(250, 250, 250),
            grey_300: rgb::Color::new(224, 224, 224),
            grey_600: rgb::Color::new(117, 117, 117),
            grey_700: rgb::Color::new(97, 97, 97),
            ink: rgb::Color::new(26, 26, 26),
            white: rgb::Color::new(255, 255, 255),
        }
    }
}

struct FontBundle<'a> {
    regular: Font,
    bold: Font,
    regular_face: rustybuzz::Face<'a>,
    bold_face: rustybuzz::Face<'a>,
    regular_upem: f32,
    bold_upem: f32,
}

fn solid_fill(color: rgb::Color) -> Fill {
    Fill {
        paint: color.into(),
        opacity: NormalizedF32::ONE,
        rule: FillRule::NonZero,
    }
}

fn solid_stroke(color: rgb::Color, width: f32) -> Stroke {
    Stroke {
        paint: color.into(),
        width,
        ..Stroke::default()
    }
}

fn sanitize_text_capped(input: &str, max_chars: usize) -> String {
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

fn sanitize_single_line(input: &str) -> String {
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

fn parse_krilla_font(bytes: Vec<u8>, label: &str) -> Result<Font, String> {
    if bytes.is_empty() {
        return Err(format!("{label} font bytes cannot be empty."));
    }
    if bytes.len() > MAX_FONT_BYTES {
        return Err(format!(
            "{label} font exceeds maximum size of {MAX_FONT_BYTES} bytes."
        ));
    }
    if rustybuzz::Face::from_slice(&bytes, 0).is_none() {
        return Err(format!(
            "{label} font bytes are not a valid OpenType/TrueType font."
        ));
    }
    // `krilla`'s `FontInfo::new` unwraps certain font header fields on malformed inputs.
    let parsed = catch_unwind(AssertUnwindSafe(|| Font::new(bytes.into(), 0)))
        .map_err(|_| format!("{label} font bytes could not be parsed safely."))?
        .ok_or_else(|| format!("{label} font bytes are not a valid OpenType/TrueType font."))?;
    let upem = parsed.units_per_em();
    if !upem.is_finite() || upem <= 0.0 {
        return Err(format!("{label} font has an invalid units-per-em metric."));
    }
    Ok(parsed)
}

fn normalize_section(raw: LedgerSectionInput, fallback_generated_at: &str) -> NormalizedSection {
    let generated_at = raw
        .generated_at
        .as_deref()
        .map(sanitize_single_line)
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| fallback_generated_at.to_string());
    let summary = LedgerSummaryInput {
        collected_display: sanitize_single_line(&raw.summary.collected_display),
        paid_count: raw.summary.paid_count,
        pending_display: sanitize_single_line(&raw.summary.pending_display),
        pending_count: raw.summary.pending_count,
        expected_display: sanitize_single_line(&raw.summary.expected_display),
        recovery_pct: sanitize_single_line(&raw.summary.recovery_pct),
        residents_count: raw.summary.residents_count,
        unbilled_count: raw.summary.unbilled_count,
    };
    let rows = raw
        .rows
        .into_iter()
        .map(|row| {
            [
                sanitize_text_capped(&row.room_bed, MAX_CELL_CHARS),
                sanitize_text_capped(&row.resident, MAX_CELL_CHARS),
                sanitize_text_capped(&row.status, MAX_CELL_CHARS),
                sanitize_text_capped(&row.billed, MAX_CELL_CHARS),
                sanitize_text_capped(&row.paid, MAX_CELL_CHARS),
                sanitize_text_capped(&row.balance, MAX_CELL_CHARS),
                sanitize_text_capped(&row.method_ref, MAX_CELL_CHARS),
            ]
        })
        .collect();
    NormalizedSection {
        month_label: sanitize_single_line(&raw.month_label),
        generated_at,
        summary,
        rows,
    }
}

fn parse_report(report_json: &str) -> Result<NormalizedReport, String> {
    if report_json.trim().is_empty() {
        return Err("Report JSON cannot be empty.".to_string());
    }
    if report_json.len() > MAX_REPORT_JSON_BYTES {
        return Err(format!(
            "Report JSON exceeds maximum size of {MAX_REPORT_JSON_BYTES} bytes."
        ));
    }

    let payload: BulkReportPayload =
        serde_json::from_str(report_json).map_err(|err| format!("Invalid report JSON: {err}"))?;

    let (title_opt, fallback_gen_opt, raw_sections) = match payload {
        BulkReportPayload::Bundle(bundle) => (bundle.title, bundle.generated_at, bundle.sections),
        BulkReportPayload::Single(single) => (
            single.title,
            single.generated_at.clone(),
            vec![LedgerSectionInput {
                month_label: single.month_label,
                generated_at: single.generated_at,
                summary: single.summary,
                rows: single.rows,
            }],
        ),
    };

    if raw_sections.is_empty() {
        return Err("Report must contain at least one section.".to_string());
    }
    if raw_sections.len() > MAX_SECTIONS {
        return Err(format!(
            "Report contains {} sections, exceeding limit of {MAX_SECTIONS}.",
            raw_sections.len()
        ));
    }

    let total_rows = raw_sections.iter().try_fold(0usize, |acc, section| {
        acc.checked_add(section.rows.len())
            .ok_or_else(|| "Report row count overflowed.".to_string())
    })?;
    if total_rows > MAX_TOTAL_ROWS {
        return Err(format!(
            "Report contains {total_rows} rows, exceeding limit of {MAX_TOTAL_ROWS}."
        ));
    }

    let title = title_opt
        .as_deref()
        .map(sanitize_single_line)
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| DEFAULT_TITLE.to_string());
    let fallback_generated_at = fallback_gen_opt
        .as_deref()
        .map(sanitize_single_line)
        .unwrap_or_default();

    let sections = raw_sections
        .into_iter()
        .map(|s| normalize_section(s, &fallback_generated_at))
        .collect();

    Ok(NormalizedReport { title, sections })
}

fn shape_line(text: &str, face: &rustybuzz::Face<'_>, upem: f32, font_size: f32) -> ShapedLine {
    if text.is_empty() {
        return ShapedLine {
            text: String::new(),
            glyphs: Vec::new(),
            width_pt: 0.0,
        };
    }
    let mut buffer = UnicodeBuffer::new();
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

    ShapedLine {
        text: text.to_string(),
        glyphs,
        width_pt: norm_advance * font_size,
    }
}

fn break_long_token(
    token: &str,
    max_width: f32,
    face: &rustybuzz::Face<'_>,
    upem: f32,
    font_size: f32,
    out: &mut Vec<ShapedLine>,
) {
    let shaped = shape_line(token, face, upem, font_size);
    if shaped.glyphs.is_empty() {
        return;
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
        let mut cluster_width_pt = shaped.glyphs[i].x_advance * font_size;
        let mut j = i + 1;
        while j < shaped.glyphs.len()
            && (shaped.glyphs[j].text_range.start == cluster_start
                || shaped.glyphs[j].text_range.start < cluster_end)
        {
            cluster_end = cluster_end.max(shaped.glyphs[j].text_range.end);
            cluster_width_pt += shaped.glyphs[j].x_advance * font_size;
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
                out.push(shape_line(text_slice, face, upem, font_size));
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
            out.push(shape_line(text_slice, face, upem, font_size));
        }
    }
}

fn wrap_and_shape(
    text: &str,
    max_width: f32,
    face: &rustybuzz::Face<'_>,
    upem: f32,
    font_size: f32,
) -> Vec<ShapedLine> {
    let safe_max = max_width.max(1.0);
    let space_w = shape_line(" ", face, upem, font_size).width_pt;
    let mut lines = Vec::new();

    for paragraph in text.split('\n') {
        let mut words = paragraph.split_whitespace();
        let Some(first) = words.next() else {
            continue;
        };

        let mut current = String::new();
        let mut current_w = 0.0f32;
        let mut current_chars = 0usize;

        for word in std::iter::once(first).chain(words) {
            let word_chars = word.chars().count();
            let word_w = shape_line(word, face, upem, font_size).width_pt;
            if current.is_empty() {
                if word_w <= safe_max && word_chars <= MAX_CHARS_PER_LINE {
                    current.push_str(word);
                    current_w = word_w;
                    current_chars = word_chars;
                } else {
                    break_long_token(word, safe_max, face, upem, font_size, &mut lines);
                }
                continue;
            }

            let candidate_w = current_w + space_w + word_w;
            let candidate_chars = current_chars + 1 + word_chars;
            if candidate_w <= safe_max && candidate_chars <= MAX_CHARS_PER_LINE {
                current.push(' ');
                current.push_str(word);
                current_w = candidate_w;
                current_chars = candidate_chars;
            } else {
                lines.push(shape_line(&current, face, upem, font_size));
                current.clear();
                current_w = 0.0;
                current_chars = 0;
                if word_w <= safe_max && word_chars <= MAX_CHARS_PER_LINE {
                    current.push_str(word);
                    current_w = word_w;
                    current_chars = word_chars;
                } else {
                    break_long_token(word, safe_max, face, upem, font_size, &mut lines);
                }
            }
        }

        if !current.is_empty() {
            lines.push(shape_line(&current, face, upem, font_size));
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

fn fill_rect(surface: &mut Surface<'_>, x: f32, y: f32, w: f32, h: f32, color: rgb::Color) {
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

fn draw_line(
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

fn draw_rounded_box(
    surface: &mut Surface<'_>,
    rect: Rect,
    radius: f32,
    fill_color: rgb::Color,
    border_color: rgb::Color,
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
    surface.set_fill(Some(solid_fill(fill_color)));
    surface.set_stroke(Some(solid_stroke(border_color, 0.75)));
    surface.draw_path(&path);
}

fn draw_shaped_line(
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

fn draw_page_footer(
    surface: &mut Surface<'_>,
    month_label: &str,
    page_number: usize,
    fonts: &FontBundle<'_>,
    palette: &Palette,
) {
    let footer_y = FOOTER_BASELINE_Y - 12.0;
    draw_line(
        surface,
        MARGIN,
        footer_y,
        MARGIN + CONTENT_WIDTH,
        footer_y,
        palette.grey_300,
        0.5,
    );
    let left = shape_line(
        &format!("Monthly Rent Ledger — {month_label}"),
        &fonts.regular_face,
        fonts.regular_upem,
        8.0,
    );
    draw_shaped_line(
        surface,
        &left,
        MARGIN,
        FOOTER_BASELINE_Y,
        &fonts.regular,
        8.0,
        palette.grey_600,
    );

    let page_text = format!("Page {page_number}");
    let right = shape_line(&page_text, &fonts.regular_face, fonts.regular_upem, 8.0);
    draw_shaped_line(
        surface,
        &right,
        MARGIN + CONTENT_WIDTH - right.width_pt,
        FOOTER_BASELINE_Y,
        &fonts.regular,
        8.0,
        palette.grey_600,
    );
}

fn draw_section_header(
    surface: &mut Surface<'_>,
    title: &str,
    section: &NormalizedSection,
    fonts: &FontBundle<'_>,
    palette: &Palette,
) -> f32 {
    let mut y = MARGIN;
    let title_line = shape_line(title, &fonts.bold_face, fonts.bold_upem, 18.0);
    draw_shaped_line(
        surface,
        &title_line,
        MARGIN,
        y + 15.0,
        &fonts.bold,
        18.0,
        palette.teal_900,
    );

    if !section.generated_at.is_empty() {
        let gen_line = shape_line(
            &format!("Generated {}", section.generated_at),
            &fonts.regular_face,
            fonts.regular_upem,
            9.0,
        );
        draw_shaped_line(
            surface,
            &gen_line,
            MARGIN + CONTENT_WIDTH - gen_line.width_pt,
            y + 11.0,
            &fonts.regular,
            9.0,
            palette.grey_600,
        );
    }

    y += 22.0;
    let subtitle = shape_line(
        &format!("Monthly Rent Ledger — {}", section.month_label),
        &fonts.regular_face,
        fonts.regular_upem,
        12.0,
    );
    draw_shaped_line(
        surface,
        &subtitle,
        MARGIN,
        y + 10.0,
        &fonts.regular,
        12.0,
        palette.grey_700,
    );

    y += 26.0;
    let box_height = 58.0;
    if let Some(kpi_rect) = Rect::from_xywh(MARGIN, y, CONTENT_WIDTH, box_height) {
        draw_rounded_box(surface, kpi_rect, 6.0, palette.grey_100, palette.grey_300);
    }

    let kpis = [
        (
            "Collected",
            section.summary.collected_display.as_str(),
            format!("{} paid", section.summary.paid_count),
        ),
        (
            "Pending",
            section.summary.pending_display.as_str(),
            format!("{} due", section.summary.pending_count),
        ),
        (
            "Total Expected",
            section.summary.expected_display.as_str(),
            format!("{}% recovery", section.summary.recovery_pct),
        ),
        (
            "Residents",
            "",
            format!("{} unbilled", section.summary.unbilled_count),
        ),
    ];
    let residents_str = section.summary.residents_count.to_string();
    let col_w = (CONTENT_WIDTH - 24.0) / 4.0;

    for (idx, (label, raw_value, sub)) in kpis.iter().enumerate() {
        let col_x = MARGIN + 12.0 + col_w * (idx as f32);
        let value = if idx == 3 {
            residents_str.as_str()
        } else {
            *raw_value
        };

        let label_line = shape_line(label, &fonts.regular_face, fonts.regular_upem, 8.5);
        draw_shaped_line(
            surface,
            &label_line,
            col_x,
            y + 18.0,
            &fonts.regular,
            8.5,
            palette.grey_700,
        );

        let value_line = shape_line(value, &fonts.bold_face, fonts.bold_upem, 11.5);
        draw_shaped_line(
            surface,
            &value_line,
            col_x,
            y + 34.0,
            &fonts.bold,
            11.5,
            palette.ink,
        );

        let sub_line = shape_line(sub, &fonts.regular_face, fonts.regular_upem, 8.0);
        draw_shaped_line(
            surface,
            &sub_line,
            col_x,
            y + 47.0,
            &fonts.regular,
            8.0,
            palette.grey_600,
        );
    }

    y + box_height + 16.0
}

fn draw_continuation_header(
    surface: &mut Surface<'_>,
    title: &str,
    month_label: &str,
    fonts: &FontBundle<'_>,
    palette: &Palette,
) -> f32 {
    let header_line = shape_line(
        &format!("{title} — {month_label} (cont.)"),
        &fonts.bold_face,
        fonts.bold_upem,
        10.0,
    );
    draw_shaped_line(
        surface,
        &header_line,
        MARGIN,
        MARGIN + 10.0,
        &fonts.bold,
        10.0,
        palette.teal_900,
    );
    MARGIN + 20.0
}

fn draw_table_header(
    surface: &mut Surface<'_>,
    y: f32,
    fonts: &FontBundle<'_>,
    palette: &Palette,
) -> f32 {
    fill_rect(
        surface,
        MARGIN,
        y,
        CONTENT_WIDTH,
        HEADER_ROW_HEIGHT,
        palette.teal_800,
    );
    let mut x = MARGIN;
    for (idx, header_text) in TABLE_HEADERS.iter().enumerate() {
        let width = COL_WIDTHS[idx];
        let shaped = shape_line(
            header_text,
            &fonts.bold_face,
            fonts.bold_upem,
            HEADER_FONT_SIZE,
        );
        let draw_x = if COL_RIGHT_ALIGN[idx] {
            x + width - CELL_PAD_X - shaped.width_pt
        } else {
            x + CELL_PAD_X
        };
        draw_shaped_line(
            surface,
            &shaped,
            draw_x,
            y + 14.0,
            &fonts.bold,
            HEADER_FONT_SIZE,
            palette.white,
        );
        x += width;
    }
    y + HEADER_ROW_HEIGHT
}

struct RowSliceParams {
    y: f32,
    height: f32,
    line_offset: usize,
    line_count: usize,
    shaded: bool,
    draw_bottom_border: bool,
}

fn row_height_for_lines(line_count: usize) -> f32 {
    CELL_PAD_Y * 2.0 + (line_count.max(1) as f32) * BODY_LINE_HEIGHT
}

fn draw_row_cells_slice(
    surface: &mut Surface<'_>,
    params: &RowSliceParams,
    cells: &[Vec<ShapedLine>; 7],
    fonts: &FontBundle<'_>,
    palette: &Palette,
) {
    if params.shaded {
        fill_rect(
            surface,
            MARGIN,
            params.y,
            CONTENT_WIDTH,
            params.height,
            palette.grey_50,
        );
    }

    let mut x = MARGIN;
    for (idx, lines) in cells.iter().enumerate() {
        let width = COL_WIDTHS[idx];
        let mut line_baseline = params.y + CELL_PAD_Y + BODY_FONT_SIZE;
        for line in lines
            .iter()
            .skip(params.line_offset)
            .take(params.line_count)
        {
            let draw_x = if COL_RIGHT_ALIGN[idx] {
                x + width - CELL_PAD_X - line.width_pt
            } else {
                x + CELL_PAD_X
            };
            draw_shaped_line(
                surface,
                line,
                draw_x,
                line_baseline,
                &fonts.regular,
                BODY_FONT_SIZE,
                palette.ink,
            );
            line_baseline += BODY_LINE_HEIGHT;
        }
        x += width;
    }

    if params.draw_bottom_border {
        draw_line(
            surface,
            MARGIN,
            params.y + params.height,
            MARGIN + CONTENT_WIDTH,
            params.y + params.height,
            palette.grey_300,
            0.5,
        );
    }
}

fn shape_row(row: &[String; 7], fonts: &FontBundle<'_>) -> ([Vec<ShapedLine>; 7], usize) {
    let mut shaped_cells: [Vec<ShapedLine>; 7] = std::array::from_fn(|_| Vec::new());
    let mut max_lines = 1usize;

    for (idx, cell) in row.iter().enumerate() {
        let usable_w = (COL_WIDTHS[idx] - CELL_PAD_X * 2.0).max(8.0);
        let lines = wrap_and_shape(
            cell,
            usable_w,
            &fonts.regular_face,
            fonts.regular_upem,
            BODY_FONT_SIZE,
        );
        if lines.len() > max_lines {
            max_lines = lines.len();
        }
        shaped_cells[idx] = lines;
    }

    (shaped_cells, max_lines)
}

fn render_report(report: &NormalizedReport, fonts: &FontBundle<'_>) -> Result<Vec<u8>, String> {
    let palette = Palette::standard();
    let page_settings = PageSettings::from_wh(PAGE_WIDTH, PAGE_HEIGHT)
        .ok_or_else(|| "Invalid A4 page dimensions.".to_string())?;

    let mut document = Document::new();
    let mut page_number = 0usize;

    for section in &report.sections {
        page_number += 1;
        let mut page = document.start_page_with(page_settings.clone());
        let mut surface = page.surface();

        let mut cursor_y =
            draw_section_header(&mut surface, &report.title, section, fonts, &palette);

        if section.rows.is_empty() {
            let empty_line = shape_line(
                &format!("No enrolled residents for {}.", section.month_label),
                &fonts.regular_face,
                fonts.regular_upem,
                11.0,
            );
            draw_shaped_line(
                &mut surface,
                &empty_line,
                MARGIN,
                cursor_y + 12.0,
                &fonts.regular,
                11.0,
                palette.grey_700,
            );
            draw_page_footer(
                &mut surface,
                &section.month_label,
                page_number,
                fonts,
                &palette,
            );
            surface.finish();
            page.finish();
            continue;
        }

        cursor_y = draw_table_header(&mut surface, cursor_y, fonts, &palette);
        let max_body_height = CONTENT_BOTTOM - (MARGIN + 20.0 + HEADER_ROW_HEIGHT);

        for (row_idx, row) in section.rows.iter().enumerate() {
            let (cells, total_lines) = shape_row(row, fonts);
            let full_height = row_height_for_lines(total_lines);
            let shaded = row_idx % 2 == 1;
            let mut line_offset = 0usize;

            // Keep normal rows intact on a fresh page; split genuinely tall rows
            // across continuation pages so no slice ever reaches the footer.
            while line_offset < total_lines {
                let remaining_lines = total_lines - line_offset;
                let needs_page_break = if line_offset == 0 {
                    if full_height <= max_body_height {
                        cursor_y + full_height > CONTENT_BOTTOM
                    } else {
                        cursor_y + row_height_for_lines(1) > CONTENT_BOTTOM
                    }
                } else {
                    true
                };

                if needs_page_break {
                    draw_page_footer(
                        &mut surface,
                        &section.month_label,
                        page_number,
                        fonts,
                        &palette,
                    );
                    surface.finish();
                    page.finish();

                    page_number += 1;
                    page = document.start_page_with(page_settings.clone());
                    surface = page.surface();
                    cursor_y = draw_continuation_header(
                        &mut surface,
                        &report.title,
                        &section.month_label,
                        fonts,
                        &palette,
                    );
                    cursor_y = draw_table_header(&mut surface, cursor_y, fonts, &palette);
                }

                let avail_height = CONTENT_BOTTOM - cursor_y;
                let max_fit_lines = ((avail_height - CELL_PAD_Y * 2.0) / BODY_LINE_HEIGHT)
                    .floor()
                    .max(1.0) as usize;
                let take_lines = remaining_lines.min(max_fit_lines);
                let slice_height = row_height_for_lines(take_lines);
                let is_last_chunk = line_offset + take_lines >= total_lines;

                draw_row_cells_slice(
                    &mut surface,
                    &RowSliceParams {
                        y: cursor_y,
                        height: slice_height,
                        line_offset,
                        line_count: take_lines,
                        shaded,
                        draw_bottom_border: is_last_chunk,
                    },
                    &cells,
                    fonts,
                    &palette,
                );
                cursor_y += slice_height;
                line_offset += take_lines;
            }
        }

        draw_page_footer(
            &mut surface,
            &section.month_label,
            page_number,
            fonts,
            &palette,
        );
        surface.finish();
        page.finish();
    }

    document
        .finish()
        .map_err(|err| format!("Failed to serialize bulk PDF: {err:?}"))
}

/// Builds a multi-page A4 rent ledger PDF (single month or multi-month annual
/// audit bundle) using embedded OpenType/TrueType font bytes.
pub fn build_bulk_rent_ledger_pdf(
    report_json: String,
    font_regular_bytes: Vec<u8>,
    font_bold_bytes: Vec<u8>,
) -> Result<Vec<u8>, String> {
    let report = parse_report(&report_json)?;

    if font_regular_bytes.is_empty() {
        return Err("Regular font bytes cannot be empty.".to_string());
    }
    if font_regular_bytes.len() > MAX_FONT_BYTES {
        return Err(format!(
            "Regular font exceeds maximum size of {MAX_FONT_BYTES} bytes."
        ));
    }
    if font_bold_bytes.is_empty() {
        return Err("Bold font bytes cannot be empty.".to_string());
    }
    if font_bold_bytes.len() > MAX_FONT_BYTES {
        return Err(format!(
            "Bold font exceeds maximum size of {MAX_FONT_BYTES} bytes."
        ));
    }

    let regular_data = font_regular_bytes.clone();
    let bold_data = font_bold_bytes.clone();
    let regular_font = parse_krilla_font(font_regular_bytes, "Regular")?;
    let bold_font = parse_krilla_font(font_bold_bytes, "Bold")?;

    let regular_face = rustybuzz::Face::from_slice(&regular_data, 0)
        .ok_or_else(|| "Regular font bytes are not a valid OpenType/TrueType font.".to_string())?;
    let bold_face = rustybuzz::Face::from_slice(&bold_data, 0)
        .ok_or_else(|| "Bold font bytes are not a valid OpenType/TrueType font.".to_string())?;

    let fonts = FontBundle {
        regular_upem: regular_font.units_per_em(),
        bold_upem: bold_font.units_per_em(),
        regular: regular_font,
        bold: bold_font,
        regular_face,
        bold_face,
    };

    render_report(&report, &fonts)
}
