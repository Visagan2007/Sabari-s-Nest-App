use hostel_core::api::bulk_pdf::build_bulk_rent_ledger_pdf;
use serde_json::json;
use std::path::PathBuf;

fn load_font(name: &str) -> Vec<u8> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../assets/fonts")
        .join(name);
    std::fs::read(&path).unwrap_or_else(|err| panic!("failed to read {}: {err}", path.display()))
}

fn count_pdf_pages(bytes: &[u8]) -> usize {
    let text = String::from_utf8_lossy(bytes);
    let mut count = 0usize;
    for marker in ["/Type /Page", "/Type/Page"] {
        let mut cursor = 0usize;
        while let Some(pos) = text[cursor..].find(marker) {
            let abs = cursor + pos;
            let after = text.as_bytes().get(abs + marker.len()).copied();
            // Exclude `/Type /Pages` and `/Type/Pages` dictionary entries.
            if after != Some(b's') {
                count += 1;
            }
            cursor = abs + marker.len();
        }
    }
    count
}

fn make_rows(count: usize) -> Vec<serde_json::Value> {
    (0..count)
        .map(|i| {
            let room = 100 + (i / 4);
            let bed = (i % 4) + 1;
            let status = match i % 4 {
                0 => "Paid",
                1 => "Partial",
                2 => "Due",
                _ => "Unbilled",
            };
            let billed = if status == "Unbilled" {
                "-"
            } else {
                "₹8,500"
            };
            let paid = match status {
                "Paid" => "₹8,500",
                "Partial" => "₹4,250.50",
                "Due" => "₹0",
                _ => "-",
            };
            let balance = match status {
                "Paid" => "₹0",
                "Partial" => "₹4,249.50",
                "Due" => "₹8,500",
                _ => "-",
            };
            let resident = if i % 17 == 0 {
                format!(
                    "Resident With An Extraordinarily Long South Indian Name #{i:03} Subramanian"
                )
            } else {
                format!("Asha Devi #{i:03}")
            };
            let method_ref = match status {
                "Paid" => format!("UPI · UTR202612181030000{i:04}"),
                "Partial" => "Cash · Desk receipt #42 (part payment)".to_string(),
                _ => "-".to_string(),
            };
            json!({
                "room_bed": format!("{room} / {bed}"),
                "resident": resident,
                "status": status,
                "billed": billed,
                "paid": paid,
                "balance": balance,
                "method_ref": method_ref,
            })
        })
        .collect()
}

#[tokio::test]
async fn builds_multipage_pdf_for_500_residents_with_rupee_glyphs() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");
    let report = json!({
        "title": "Sabari's Nest Hostel",
        "month_label": "December 2026",
        "generated_at": "18 Dec 2026, 10:30 AM",
        "summary": {
            "collected_display": "₹15,93,812.50",
            "paid_count": 125,
            "pending_display": "₹15,93,687.50",
            "pending_count": 250,
            "expected_display": "₹31,87,500",
            "recovery_pct": "50.0",
            "residents_count": 500,
            "unbilled_count": 125
        },
        "rows": make_rows(500)
    });

    let pdf = build_bulk_rent_ledger_pdf(report.to_string(), regular, bold)
        .await
        .expect("500-resident bulk PDF should build cleanly");

    assert!(pdf.starts_with(b"%PDF-"), "PDF must start with %PDF-");
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"), "PDF must end with %%EOF trailer");
    assert!(
        count_pdf_pages(&pdf) > 5,
        "500 wrapped rows should paginate across multiple A4 pages, got {}",
        count_pdf_pages(&pdf)
    );
}

#[tokio::test]
async fn builds_multi_month_annual_bundle_with_separate_sections() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");
    let bundle = json!({
        "title": "Sabari's Nest Hostel",
        "generated_at": "20 Dec 2026, 09:00 AM",
        "sections": [
            {
                "month_label": "October 2026",
                "summary": {
                    "collected_display": "₹17,000",
                    "paid_count": 2,
                    "pending_display": "₹0",
                    "pending_count": 0,
                    "expected_display": "₹17,000",
                    "recovery_pct": "100.0",
                    "residents_count": 2,
                    "unbilled_count": 0
                },
                "rows": make_rows(2)
            },
            {
                "month_label": "November 2026",
                "summary": {
                    "collected_display": "₹25,500",
                    "paid_count": 3,
                    "pending_display": "₹8,500",
                    "pending_count": 1,
                    "expected_display": "₹34,000",
                    "recovery_pct": "75.0",
                    "residents_count": 4,
                    "unbilled_count": 0
                },
                "rows": make_rows(4)
            },
            {
                "month_label": "December 2026",
                "summary": {
                    "collected_display": "₹0",
                    "paid_count": 0,
                    "pending_display": "₹0",
                    "pending_count": 0,
                    "expected_display": "₹0",
                    "recovery_pct": "0.0",
                    "residents_count": 0,
                    "unbilled_count": 0
                },
                "rows": []
            }
        ]
    });

    let pdf = build_bulk_rent_ledger_pdf(bundle.to_string(), regular, bold)
        .await
        .expect("annual bundle PDF should build cleanly");

    assert!(pdf.starts_with(b"%PDF-"));
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"));
    assert!(
        count_pdf_pages(&pdf) >= 3,
        "each section starts on a fresh page, expected >= 3 pages, got {}",
        count_pdf_pages(&pdf)
    );
}

#[tokio::test]
async fn rejects_invalid_json_empty_fonts_corrupt_fonts_and_empty_sections_without_panic() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");
    let valid_report = json!({
        "month_label": "December 2026",
        "generated_at": "18 Dec 2026, 10:30 AM",
        "summary": {
            "collected_display": "₹0",
            "paid_count": 0,
            "pending_display": "₹0",
            "pending_count": 0,
            "expected_display": "₹0",
            "recovery_pct": "0.0",
            "residents_count": 0,
            "unbilled_count": 0
        },
        "rows": []
    })
    .to_string();

    assert!(
        build_bulk_rent_ledger_pdf(String::new(), regular.clone(), bold.clone())
            .await
            .is_err()
    );
    assert!(
        build_bulk_rent_ledger_pdf("{not-json".to_string(), regular.clone(), bold.clone())
            .await
            .is_err()
    );
    assert!(
        build_bulk_rent_ledger_pdf(valid_report.clone(), Vec::new(), bold.clone())
            .await
            .is_err()
    );
    assert!(
        build_bulk_rent_ledger_pdf(valid_report.clone(), regular.clone(), Vec::new())
            .await
            .is_err()
    );
    assert!(build_bulk_rent_ledger_pdf(
        valid_report.clone(),
        b"corrupt-ttf".to_vec(),
        bold.clone()
    )
    .await
    .is_err());
    assert!(
        build_bulk_rent_ledger_pdf(valid_report, regular.clone(), vec![0, 1, 2, 3, 4])
            .await
            .is_err()
    );
    assert!(
        build_bulk_rent_ledger_pdf(json!({"sections": []}).to_string(), regular, bold)
            .await
            .is_err()
    );
}

#[tokio::test]
async fn rejects_unbounded_report_and_font_payloads() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");
    let oversized_json = " ".repeat((16 * 1024 * 1024) + 1);
    assert!(
        build_bulk_rent_ledger_pdf(oversized_json, regular.clone(), bold.clone())
            .await
            .is_err()
    );

    let valid_report = json!({
        "month_label": "December 2026",
        "generated_at": "18 Dec 2026, 10:30 AM",
        "summary": {
            "collected_display": "₹0",
            "paid_count": 0,
            "pending_display": "₹0",
            "pending_count": 0,
            "expected_display": "₹0",
            "recovery_pct": "0.0",
            "residents_count": 0,
            "unbilled_count": 0
        },
        "rows": []
    })
    .to_string();
    let oversized_font = vec![0u8; (16 * 1024 * 1024) + 1];
    assert!(
        build_bulk_rent_ledger_pdf(valid_report, oversized_font, bold)
            .await
            .is_err()
    );
}

#[tokio::test]
async fn splits_tall_multiline_row_across_continuation_pages_without_overflow() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");
    // 160 explicit lines exceeds two full A4 continuation bodies (~68 lines each).
    // With a single row, page count can only reach >= 3 if the row itself splits cleanly
    // across continuation pages (without clipping off page 2).
    let tall_notes = (1..=160)
        .map(|n| format!("Audit line {n:03}"))
        .collect::<Vec<_>>()
        .join("\n");
    let report = json!({
        "title": "Sabari's Nest Hostel",
        "month_label": "December 2026",
        "generated_at": "20 Dec 2026, 10:00 AM",
        "summary": {
            "collected_display": "₹8,500",
            "paid_count": 1,
            "pending_display": "₹0",
            "pending_count": 0,
            "expected_display": "₹8,500",
            "recovery_pct": "100.0",
            "residents_count": 1,
            "unbilled_count": 0
        },
        "rows": [
            {
                "room_bed": "101 / 1",
                "resident": "Tall Audit Entry",
                "status": "Paid",
                "billed": "₹8,500",
                "paid": "₹8,500",
                "balance": "₹0",
                "method_ref": tall_notes
            }
        ]
    });

    let pdf = build_bulk_rent_ledger_pdf(report.to_string(), regular, bold)
        .await
        .expect("tall multi-line row PDF should build cleanly");

    assert!(pdf.starts_with(b"%PDF-"));
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"));
    let pages = count_pdf_pages(&pdf);
    assert!(
        pages >= 3,
        "160-line cell must split across >= 3 A4 pages without clipping past footer, got {pages}"
    );
}

#[tokio::test]
async fn handles_zero_width_token_and_oversized_cell_linearly_with_bounded_pages() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");
    let zero_width_token = "\u{200B}".repeat(12_000);
    let oversized_cell = "ABCDEFGHIJ".repeat(5_000); // 50,000 chars
    let report = json!({
        "title": "Sabari's Nest Hostel",
        "month_label": "December 2026",
        "generated_at": "20 Dec 2026, 10:00 AM",
        "summary": {
            "collected_display": "₹0",
            "paid_count": 0,
            "pending_display": "₹0",
            "pending_count": 0,
            "expected_display": "₹0",
            "recovery_pct": "0.0",
            "residents_count": 2,
            "unbilled_count": 2
        },
        "rows": [
            {
                "room_bed": "101 / 1",
                "resident": zero_width_token,
                "status": "Unbilled",
                "billed": "-",
                "paid": "-",
                "balance": "-",
                "method_ref": "-"
            },
            {
                "room_bed": "101 / 2",
                "resident": "Oversized Cell Check",
                "status": "Unbilled",
                "billed": "-",
                "paid": "-",
                "balance": "-",
                "method_ref": oversized_cell
            }
        ]
    });

    let start = std::time::Instant::now();
    let pdf = build_bulk_rent_ledger_pdf(report.to_string(), regular, bold)
        .await
        .expect("pathological cell inputs should render cleanly and quickly");
    let elapsed = start.elapsed();

    assert!(pdf.starts_with(b"%PDF-"));
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"));
    let pages = count_pdf_pages(&pdf);
    assert!(
        pages <= 10,
        "per-cell cap must bound pathological cell pagination to <= 10 pages, got {pages}"
    );
    assert!(
        elapsed.as_secs() < 5,
        "zero-width/oversized cells must complete quickly without O(n^2) shaping, took {elapsed:?}"
    );
}
