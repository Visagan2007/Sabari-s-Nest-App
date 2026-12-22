use krilla::color::rgb;
use krilla::geom::{PathBuilder, Rect};
use krilla::page::PageSettings;
use krilla::surface::Surface;
use krilla::Document;
use rxing::qrcode::common::ErrorCorrectionLevel;
use rxing::qrcode::encoder::qrcode_encoder;
use serde::Deserialize;

use hostel_shared::pdf_layout::{
    draw_line, draw_rounded_box, draw_shaped_line, fill_rect, sanitize_single_line,
    sanitize_text_capped, shape_line, solid_fill, with_font_bundle, wrap_and_shape, FontBundle,
    PAGE_HEIGHT, PAGE_WIDTH,
};

const MAX_RECEIPT_JSON_BYTES: usize = 256 * 1024;
const MAX_QR_DATA_BYTES: usize = 2048;
const MAX_BADGE_CHARS: usize = 32;
const QR_QUIET_ZONE_MODULES: u32 = 4;
const QR_BOX_SIZE_PT: f32 = 96.0;

const MARGIN: f32 = 40.0;
const CONTENT_WIDTH: f32 = PAGE_WIDTH - MARGIN * 2.0;
const CONTENT_BOTTOM: f32 = PAGE_HEIGHT - 68.0;
const FOOTER_BASELINE_Y: f32 = PAGE_HEIGHT - 40.0;
const ROW_COL_GAP: f32 = 12.0;
const ROW_COL_WIDTH: f32 = (CONTENT_WIDTH - ROW_COL_GAP) * 0.5;
const ROW_PAD_Y: f32 = 4.0;
const BODY_FONT_SIZE: f32 = 10.5;
const BODY_LINE_HEIGHT: f32 = 14.0;
const STRONG_FONT_SIZE: f32 = 13.0;
const STRONG_LINE_HEIGHT: f32 = 17.0;

#[derive(Deserialize)]
struct ReceiptPayloadInput {
    title: String,
    receipt_number: String,
    issued: String,
    status_label: String,
    #[serde(default)]
    is_paid: Option<bool>,
    hostel_name: String,
    payee_name: String,
    upi_id: String,
    ifsc: String,
    bank_branch: String,
    resident_name: String,
    room_bed_label: String,
    month_year: String,
    #[serde(default)]
    due_date_text: Option<String>,
    #[serde(default)]
    has_breakdown: bool,
    #[serde(default)]
    room_rent_text: Option<String>,
    #[serde(default)]
    mess_charges_text: Option<String>,
    consolidated_amount_text: String,
    #[serde(default)]
    amount_received_text: Option<String>,
    total_label: String,
    total_value_text: String,
    #[serde(default)]
    qr_data: Option<String>,
}

struct NormalizedReceipt {
    title: String,
    receipt_number: String,
    issued: String,
    status_label: String,
    is_paid: bool,
    hostel_name: String,
    payee_name: String,
    upi_id: String,
    ifsc: String,
    bank_branch: String,
    resident_name: String,
    room_bed_label: String,
    month_year: String,
    due_date_text: Option<String>,
    has_breakdown: bool,
    room_rent_text: Option<String>,
    mess_charges_text: Option<String>,
    consolidated_amount_text: String,
    amount_received_text: Option<String>,
    total_label: String,
    total_value_text: String,
    qr_data: Option<String>,
}

struct ReceiptPalette {
    brand: rgb::Color,
    muted: rgb::Color,
    overdue_red: rgb::Color,
    divider: rgb::Color,
    ink: rgb::Color,
    white: rgb::Color,
}

impl ReceiptPalette {
    fn standard() -> Self {
        Self {
            brand: rgb::Color::new(0x3A, 0x65, 0x5B),
            muted: rgb::Color::new(0x6E, 0x76, 0x72),
            overdue_red: rgb::Color::new(0xC7, 0x65, 0x65),
            divider: rgb::Color::new(0xE0, 0xE0, 0xE0),
            ink: rgb::Color::new(0x00, 0x00, 0x00),
            white: rgb::Color::new(0xFF, 0xFF, 0xFF),
        }
    }
}

fn sanitize_optional(input: Option<&str>) -> Option<String> {
    input
        .map(sanitize_single_line)
        .filter(|value| !value.trim().is_empty())
}

fn parse_receipt(receipt_json: &str) -> Result<NormalizedReceipt, String> {
    if receipt_json.trim().is_empty() {
        return Err("Receipt JSON cannot be empty.".to_string());
    }
    if receipt_json.len() > MAX_RECEIPT_JSON_BYTES {
        return Err(format!(
            "Receipt JSON exceeds maximum size of {MAX_RECEIPT_JSON_BYTES} bytes."
        ));
    }

    let raw: ReceiptPayloadInput =
        serde_json::from_str(receipt_json).map_err(|err| format!("Invalid receipt JSON: {err}"))?;

    let status_label = sanitize_text_capped(&raw.status_label, MAX_BADGE_CHARS).replace('\n', " ");
    let is_paid = raw
        .is_paid
        .unwrap_or_else(|| status_label.trim().eq_ignore_ascii_case("PAID"));

    let qr_data = if is_paid {
        None
    } else {
        match raw.qr_data {
            Some(value) if !value.trim().is_empty() => {
                if value.len() > MAX_QR_DATA_BYTES {
                    return Err(format!(
                        "QR data exceeds maximum size of {MAX_QR_DATA_BYTES} bytes."
                    ));
                }
                if value.chars().any(char::is_control) {
                    return Err("QR data cannot contain control characters.".to_string());
                }
                Some(value)
            }
            _ => None,
        }
    };

    Ok(NormalizedReceipt {
        title: sanitize_single_line(&raw.title),
        receipt_number: sanitize_single_line(&raw.receipt_number),
        issued: sanitize_single_line(&raw.issued),
        status_label,
        is_paid,
        hostel_name: sanitize_single_line(&raw.hostel_name),
        payee_name: sanitize_single_line(&raw.payee_name),
        upi_id: sanitize_single_line(&raw.upi_id),
        ifsc: sanitize_single_line(&raw.ifsc),
        bank_branch: sanitize_single_line(&raw.bank_branch),
        resident_name: sanitize_single_line(&raw.resident_name),
        room_bed_label: sanitize_single_line(&raw.room_bed_label),
        month_year: sanitize_single_line(&raw.month_year),
        due_date_text: sanitize_optional(raw.due_date_text.as_deref()),
        has_breakdown: raw.has_breakdown,
        room_rent_text: sanitize_optional(raw.room_rent_text.as_deref()),
        mess_charges_text: sanitize_optional(raw.mess_charges_text.as_deref()),
        consolidated_amount_text: sanitize_single_line(&raw.consolidated_amount_text),
        amount_received_text: sanitize_optional(raw.amount_received_text.as_deref()),
        total_label: sanitize_single_line(&raw.total_label),
        total_value_text: sanitize_single_line(&raw.total_value_text),
        qr_data,
    })
}

fn draw_footer(surface: &mut Surface<'_>, fonts: &FontBundle<'_>, palette: &ReceiptPalette) {
    let line = shape_line(
        "This is a computer-generated document and does not require a signature.",
        &fonts.regular_face,
        fonts.regular_upem,
        8.5,
    );
    draw_shaped_line(
        surface,
        &line,
        MARGIN,
        FOOTER_BASELINE_Y,
        &fonts.regular,
        8.5,
        palette.muted,
    );
}

// Keep page transitions clean without unsafe or self-referential borrows.
fn render_with_pagination(
    receipt: &NormalizedReceipt,
    fonts: &FontBundle<'_>,
) -> Result<Vec<u8>, String> {
    let palette = ReceiptPalette::standard();
    let page_settings = PageSettings::from_wh(PAGE_WIDTH, PAGE_HEIGHT)
        .ok_or_else(|| "Invalid A4 page dimensions.".to_string())?;

    let mut document = Document::new();
    let mut page = document.start_page_with(page_settings.clone());
    let mut surface = page.surface();
    let mut cursor_y = MARGIN;

    // Build layout into a list of logical blocks, then emit across A4 pages.
    let status_color = if receipt.is_paid {
        palette.brand
    } else {
        palette.overdue_red
    };

    // Header: hostel name + stroke-only status badge.
    let badge_font_size = 10.5;
    let badge_line = shape_line(
        &receipt.status_label,
        &fonts.bold_face,
        fonts.bold_upem,
        badge_font_size,
    );
    let badge_w = (badge_line.width_pt + 20.0).min(CONTENT_WIDTH * 0.45);
    let badge_h = 22.0;
    let hostel_max_w = (CONTENT_WIDTH - badge_w - 12.0).max(80.0);
    let hostel_lines = wrap_and_shape(
        &receipt.hostel_name,
        hostel_max_w,
        &fonts.bold_face,
        fonts.bold_upem,
        22.0,
    );
    let hostel_line_h = 26.0;
    let hostel_block_h = hostel_lines.len().max(1) as f32 * hostel_line_h;

    for (idx, line) in hostel_lines.iter().enumerate() {
        draw_shaped_line(
            &mut surface,
            line,
            MARGIN,
            cursor_y + 19.0 + idx as f32 * hostel_line_h,
            &fonts.bold,
            22.0,
            palette.brand,
        );
    }
    let badge_x = MARGIN + CONTENT_WIDTH - badge_w;
    let badge_y = cursor_y + 2.0;
    if let Some(badge_rect) = Rect::from_xywh(badge_x, badge_y, badge_w, badge_h) {
        // Stroke-only badge avoids extra filled rectangles in receipts without a QR code.
        draw_rounded_box(&mut surface, badge_rect, 4.0, None, status_color, 1.0);
    }
    let badge_text_x = badge_x + (badge_w - badge_line.width_pt) * 0.5;
    draw_shaped_line(
        &mut surface,
        &badge_line,
        badge_text_x.max(badge_x + 4.0),
        badge_y + 14.5,
        &fonts.bold,
        badge_font_size,
        status_color,
    );
    cursor_y += hostel_block_h.max(badge_h + 2.0) + 4.0;

    // Payee subtitle.
    let payee_lines = wrap_and_shape(
        &receipt.payee_name,
        CONTENT_WIDTH,
        &fonts.regular_face,
        fonts.regular_upem,
        10.0,
    );
    for line in &payee_lines {
        draw_shaped_line(
            &mut surface,
            line,
            MARGIN,
            cursor_y + 9.0,
            &fonts.regular,
            10.0,
            palette.muted,
        );
        cursor_y += 13.0;
    }

    cursor_y += 20.0;

    // Receipt / Invoice title.
    let title_lines = wrap_and_shape(
        &receipt.title,
        CONTENT_WIDTH,
        &fonts.bold_face,
        fonts.bold_upem,
        15.0,
    );
    for line in &title_lines {
        draw_shaped_line(
            &mut surface,
            line,
            MARGIN,
            cursor_y + 12.0,
            &fonts.bold,
            15.0,
            palette.ink,
        );
        cursor_y += 19.0;
    }
    cursor_y += 3.0;

    // Receipt number and issued date.
    let meta_text = format!(
        "No. {}   \u{2022}   Issued {}",
        receipt.receipt_number, receipt.issued
    );
    let meta_lines = wrap_and_shape(
        &meta_text,
        CONTENT_WIDTH,
        &fonts.regular_face,
        fonts.regular_upem,
        10.0,
    );
    for line in &meta_lines {
        draw_shaped_line(
            &mut surface,
            line,
            MARGIN,
            cursor_y + 9.0,
            &fonts.regular,
            10.0,
            palette.muted,
        );
        cursor_y += 13.0;
    }

    // Collect rows & dividers cleanly so pagination can break between items safely.
    enum ReceiptElement {
        Divider(f32),
        Row {
            label: String,
            value: String,
            strong: bool,
        },
        QrSection {
            qr_data: String,
            upi_id: String,
            ifsc: String,
            bank_branch: String,
        },
    }

    let mut elements = vec![
        ReceiptElement::Divider(14.0),
        ReceiptElement::Row {
            label: "Resident".to_string(),
            value: receipt.resident_name.clone(),
            strong: false,
        },
        ReceiptElement::Row {
            label: "Room / Bed".to_string(),
            value: receipt.room_bed_label.clone(),
            strong: false,
        },
        ReceiptElement::Row {
            label: "Billing cycle".to_string(),
            value: receipt.month_year.clone(),
            strong: false,
        },
    ];
    if let Some(due_date) = &receipt.due_date_text {
        elements.push(ReceiptElement::Row {
            label: "Due date".to_string(),
            value: due_date.clone(),
            strong: false,
        });
    }

    elements.push(ReceiptElement::Divider(12.0));
    if receipt.has_breakdown {
        if let Some(room_rent) = &receipt.room_rent_text {
            elements.push(ReceiptElement::Row {
                label: "Room rent & maintenance".to_string(),
                value: room_rent.clone(),
                strong: false,
            });
        }
        if let Some(mess_charges) = &receipt.mess_charges_text {
            elements.push(ReceiptElement::Row {
                label: "Mess & dining".to_string(),
                value: mess_charges.clone(),
                strong: false,
            });
        }
    } else {
        elements.push(ReceiptElement::Row {
            label: "Rent, room & mess (consolidated)".to_string(),
            value: receipt.consolidated_amount_text.clone(),
            strong: false,
        });
    }
    if let Some(amount_received) = &receipt.amount_received_text {
        elements.push(ReceiptElement::Row {
            label: "Amount received".to_string(),
            value: amount_received.clone(),
            strong: false,
        });
    }

    elements.push(ReceiptElement::Divider(12.0));
    elements.push(ReceiptElement::Row {
        label: receipt.total_label.clone(),
        value: receipt.total_value_text.clone(),
        strong: true,
    });

    if !receipt.is_paid {
        if let Some(qr_data) = &receipt.qr_data {
            elements.push(ReceiptElement::QrSection {
                qr_data: qr_data.clone(),
                upi_id: receipt.upi_id.clone(),
                ifsc: receipt.ifsc.clone(),
                bank_branch: receipt.bank_branch.clone(),
            });
        }
    }

    for element in elements {
        match element {
            ReceiptElement::Divider(half_gap) => {
                if cursor_y + half_gap * 2.0 > CONTENT_BOTTOM && cursor_y > MARGIN {
                    draw_footer(&mut surface, fonts, &palette);
                    surface.finish();
                    page.finish();
                    page = document.start_page_with(page_settings.clone());
                    surface = page.surface();
                    cursor_y = MARGIN;
                }
                let line_y = cursor_y + half_gap;
                draw_line(
                    &mut surface,
                    MARGIN,
                    line_y,
                    MARGIN + CONTENT_WIDTH,
                    line_y,
                    palette.divider,
                    0.75,
                );
                cursor_y += half_gap * 2.0;
            }
            ReceiptElement::Row {
                label,
                value,
                strong,
            } => {
                let label_lines = wrap_and_shape(
                    &label,
                    ROW_COL_WIDTH,
                    &fonts.regular_face,
                    fonts.regular_upem,
                    BODY_FONT_SIZE,
                );
                let (val_font, val_face, val_upem, val_size, val_line_h, val_color) = if strong {
                    (
                        &fonts.bold,
                        &fonts.bold_face,
                        fonts.bold_upem,
                        STRONG_FONT_SIZE,
                        STRONG_LINE_HEIGHT,
                        palette.brand,
                    )
                } else {
                    (
                        &fonts.regular,
                        &fonts.regular_face,
                        fonts.regular_upem,
                        BODY_FONT_SIZE,
                        BODY_LINE_HEIGHT,
                        palette.ink,
                    )
                };
                let value_lines =
                    wrap_and_shape(&value, ROW_COL_WIDTH, val_face, val_upem, val_size);
                let label_h = label_lines.len().max(1) as f32 * BODY_LINE_HEIGHT;
                let value_h = value_lines.len().max(1) as f32 * val_line_h;
                let row_h = label_h.max(value_h) + ROW_PAD_Y * 2.0;

                if cursor_y + row_h > CONTENT_BOTTOM && cursor_y > MARGIN {
                    draw_footer(&mut surface, fonts, &palette);
                    surface.finish();
                    page.finish();
                    page = document.start_page_with(page_settings.clone());
                    surface = page.surface();
                    cursor_y = MARGIN;
                }

                let label_start_y = cursor_y + ROW_PAD_Y + BODY_FONT_SIZE;
                for (idx, line) in label_lines.iter().enumerate() {
                    draw_shaped_line(
                        &mut surface,
                        line,
                        MARGIN,
                        label_start_y + idx as f32 * BODY_LINE_HEIGHT,
                        &fonts.regular,
                        BODY_FONT_SIZE,
                        palette.muted,
                    );
                }
                let value_start_y = cursor_y + ROW_PAD_Y + val_size;
                for (idx, line) in value_lines.iter().enumerate() {
                    let draw_x = MARGIN + CONTENT_WIDTH - line.width_pt;
                    draw_shaped_line(
                        &mut surface,
                        line,
                        draw_x,
                        value_start_y + idx as f32 * val_line_h,
                        val_font,
                        val_size,
                        val_color,
                    );
                }
                cursor_y += row_h;
            }
            ReceiptElement::QrSection {
                qr_data,
                upi_id,
                ifsc,
                bank_branch,
            } => {
                let info_x = MARGIN + QR_BOX_SIZE_PT + 16.0;
                let info_w = (CONTENT_WIDTH - QR_BOX_SIZE_PT - 16.0).max(80.0);
                let info_text = format!(
                    "Scan with any UPI app to pay.\nUPI ID: {upi_id}\nIFSC: {ifsc}  \u{2022}  {bank_branch}"
                );
                let info_lines = wrap_and_shape(
                    &info_text,
                    info_w,
                    &fonts.regular_face,
                    fonts.regular_upem,
                    10.0,
                );
                let info_line_h = 14.0;
                let info_h = info_lines.len().max(1) as f32 * info_line_h;
                let block_h = QR_BOX_SIZE_PT.max(info_h);

                cursor_y += 28.0;
                if cursor_y + block_h > CONTENT_BOTTOM && cursor_y > MARGIN {
                    draw_footer(&mut surface, fonts, &palette);
                    surface.finish();
                    page.finish();
                    page = document.start_page_with(page_settings.clone());
                    surface = page.surface();
                    cursor_y = MARGIN;
                }

                draw_qr_matrix(&mut surface, &qr_data, MARGIN, cursor_y, &palette)?;

                let info_top_y = cursor_y + (block_h - info_h) * 0.5;
                for (idx, line) in info_lines.iter().enumerate() {
                    draw_shaped_line(
                        &mut surface,
                        line,
                        info_x,
                        info_top_y + 9.5 + idx as f32 * info_line_h,
                        &fonts.regular,
                        10.0,
                        palette.muted,
                    );
                }
                cursor_y += block_h;
            }
        }
    }

    draw_footer(&mut surface, fonts, &palette);
    surface.finish();
    page.finish();

    document
        .finish()
        .map_err(|err| format!("Failed to serialize receipt PDF: {err:?}"))
}

fn draw_qr_matrix(
    surface: &mut Surface<'_>,
    qr_data: &str,
    origin_x: f32,
    origin_y: f32,
    palette: &ReceiptPalette,
) -> Result<(), String> {
    let qr = qrcode_encoder::encode(qr_data, ErrorCorrectionLevel::M)
        .map_err(|err| format!("Failed to encode UPI QR code: {err:?}"))?;
    let matrix = qr
        .getMatrix()
        .as_ref()
        .ok_or_else(|| "QR encoder returned an empty matrix.".to_string())?;
    let cols = matrix.getWidth();
    let rows = matrix.getHeight();
    if cols == 0 || rows == 0 {
        return Err("QR encoder returned a zero-sized matrix.".to_string());
    }

    let total_cols = cols.saturating_add(QR_QUIET_ZONE_MODULES * 2);
    let total_rows = rows.saturating_add(QR_QUIET_ZONE_MODULES * 2);
    let module_w = QR_BOX_SIZE_PT / total_cols as f32;
    let module_h = QR_BOX_SIZE_PT / total_rows as f32;

    fill_rect(
        surface,
        origin_x,
        origin_y,
        QR_BOX_SIZE_PT,
        QR_BOX_SIZE_PT,
        palette.white,
    );

    let mut pb = PathBuilder::new();
    for y in 0..rows {
        let rect_y = origin_y + (y + QR_QUIET_ZONE_MODULES) as f32 * module_h;
        let mut x = 0u32;
        while x < cols {
            if matrix.get(x, y) == 0 {
                x += 1;
                continue;
            }
            let run_start = x;
            while x < cols && matrix.get(x, y) != 0 {
                x += 1;
            }
            let run_len = x - run_start;
            if let Some(rect) = Rect::from_xywh(
                origin_x + (run_start + QR_QUIET_ZONE_MODULES) as f32 * module_w,
                rect_y,
                run_len as f32 * module_w,
                module_h,
            ) {
                pb.push_rect(rect);
            }
        }
    }
    if let Some(path) = pb.finish() {
        surface.set_stroke(None);
        surface.set_fill(Some(solid_fill(palette.ink)));
        surface.draw_path(&path);
    }

    Ok(())
}

/// Builds an A4 student rent receipt or invoice PDF using embedded
/// OpenType/TrueType fonts and vector QR encoding via `rxing`.
pub async fn build_receipt_pdf(
    receipt_json: String,
    font_regular_bytes: Vec<u8>,
    font_bold_bytes: Vec<u8>,
) -> Result<Vec<u8>, String> {
    crate::api::run_cpu_task(move || {
        let receipt = parse_receipt(&receipt_json)?;
        with_font_bundle(font_regular_bytes, font_bold_bytes, |fonts| {
            render_with_pagination(&receipt, fonts)
        })
    })
    .await?
}
