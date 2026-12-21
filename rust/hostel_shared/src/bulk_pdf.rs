use std::borrow::Cow;

use krilla::color::rgb;
use krilla::geom::Rect;
use krilla::page::PageSettings;
use krilla::surface::Surface;
use krilla::Document;
use serde::Deserialize;

use crate::pdf_layout::{
    draw_line, draw_rounded_box, draw_shaped_line, fill_rect, sanitize_single_line,
    sanitize_text_capped, shape_line, with_font_bundle, wrap_and_shape, FontBundle, ShapedLine,
    PAGE_HEIGHT, PAGE_WIDTH,
};

const MAX_REPORT_JSON_BYTES: usize = 16 * 1024 * 1024;
const MAX_SECTIONS: usize = 120;
const MAX_TOTAL_ROWS: usize = 50_000;
const MAX_CELL_CHARS: usize = 4_000;

const DEFAULT_TITLE: &str = "Sabari's Nest Hostel";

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
        draw_rounded_box(
            surface,
            kpi_rect,
            6.0,
            Some(palette.grey_100),
            palette.grey_300,
            0.75,
        );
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
    report_json: &str,
    font_regular_bytes: impl Into<Cow<'static, [u8]>>,
    font_bold_bytes: impl Into<Cow<'static, [u8]>>,
) -> Result<Vec<u8>, String> {
    let report = parse_report(report_json)?;
    with_font_bundle(font_regular_bytes, font_bold_bytes, |fonts| {
        render_report(&report, fonts)
    })
}
