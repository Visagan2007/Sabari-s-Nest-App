#![cfg(feature = "pdf")]

use hostel_shared::pdf::build_bulk_rent_ledger_pdf;
use hostel_shared::pdf_layout::{shape_line, with_font_bundle, wrap_and_shape};
use serde_json::json;

static NOTO_SANS_REGULAR: &[u8] = include_bytes!("../assets/fonts/NotoSans-Regular.ttf");
static NOTO_SANS_BOLD: &[u8] = include_bytes!("../assets/fonts/NotoSans-Bold.ttf");

#[test]
fn shared_bulk_pdf_builds_from_static_slices_with_rupee_glyphs() {
    let report = json!({
        "title": "Sabari's Nest Hostel",
        "month_label": "December 2026",
        "generated_at": "22 Dec 2026, 10:00 AM",
        "summary": {
            "collected_display": "₹8,500",
            "paid_count": 1,
            "pending_display": "₹4,250",
            "pending_count": 1,
            "expected_display": "₹12,750",
            "recovery_pct": "66.7",
            "residents_count": 2,
            "unbilled_count": 0
        },
        "rows": [
            {
                "room_bed": "101 / 1",
                "resident": "Ananya Rao",
                "status": "Paid",
                "billed": "₹8,500",
                "paid": "₹8,500",
                "balance": "₹0",
                "method_ref": "UPI · UTR001"
            },
            {
                "room_bed": "101 / 2",
                "resident": "Karthik",
                "status": "Partial",
                "billed": "₹4,250",
                "paid": "₹0",
                "balance": "₹4,250",
                "method_ref": "-"
            }
        ]
    });

    let pdf = build_bulk_rent_ledger_pdf(&report.to_string(), NOTO_SANS_REGULAR, NOTO_SANS_BOLD)
        .expect("shared bulk PDF should render from static font slices");
    assert!(pdf.starts_with(b"%PDF-"));
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"));
}

#[test]
fn shared_bulk_pdf_validates_fonts_and_json_cleanly() {
    let valid_report = json!({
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
    })
    .to_string();

    assert!(build_bulk_rent_ledger_pdf("", NOTO_SANS_REGULAR, NOTO_SANS_BOLD).is_err());
    assert!(build_bulk_rent_ledger_pdf("{bad", NOTO_SANS_REGULAR, NOTO_SANS_BOLD).is_err());
    assert!(build_bulk_rent_ledger_pdf(&valid_report, Vec::new(), NOTO_SANS_BOLD).is_err());
    assert!(build_bulk_rent_ledger_pdf(&valid_report, NOTO_SANS_REGULAR, b"bad".to_vec()).is_err());
}

#[test]
fn vendored_shared_fonts_match_root_assets_byte_for_byte() {
    assert_eq!(
        include_bytes!("../assets/fonts/NotoSans-Regular.ttf").as_slice(),
        include_bytes!("../../../assets/fonts/NotoSans-Regular.ttf").as_slice()
    );
    assert_eq!(
        include_bytes!("../assets/fonts/NotoSans-Bold.ttf").as_slice(),
        include_bytes!("../../../assets/fonts/NotoSans-Bold.ttf").as_slice()
    );
    assert_eq!(
        include_bytes!("../assets/fonts/NotoSans-OFL.txt").as_slice(),
        include_bytes!("../../../assets/fonts/NotoSans-OFL.txt").as_slice()
    );
}

#[test]
fn font_cache_and_wrap_and_shape_produce_identical_output_across_repeated_calls() {
    let report = json!({
        "title": "Sabari's Nest Hostel",
        "month_label": "December 2026",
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
                "resident": "Ananya",
                "status": "Paid",
                "billed": "₹8,500",
                "paid": "₹8,500",
                "balance": "₹0",
                "method_ref": "UPI"
            }
        ]
    })
    .to_string();

    let first = build_bulk_rent_ledger_pdf(&report, NOTO_SANS_REGULAR, NOTO_SANS_BOLD)
        .expect("first static-slice render");
    let second =
        build_bulk_rent_ledger_pdf(&report, NOTO_SANS_REGULAR.to_vec(), NOTO_SANS_BOLD.to_vec())
            .expect("cached owned-vec render");
    assert_eq!(first, second);

    with_font_bundle(NOTO_SANS_REGULAR, NOTO_SANS_BOLD, |fonts| {
        let single = wrap_and_shape("Paid", 120.0, &fonts.regular_face, fonts.regular_upem, 8.0);
        assert_eq!(single.len(), 1);
        let direct = shape_line("Paid", &fonts.regular_face, fonts.regular_upem, 8.0);
        assert_eq!(single[0].text, direct.text);
        assert!((single[0].width_pt - direct.width_pt).abs() < 1e-4);
        assert_eq!(single[0].glyphs.len(), direct.glyphs.len());

        let wrapped = wrap_and_shape(
            "Room101 Paid AnanyaRaoVeryLongTokenThatMustWrapCleanlyAcrossLines",
            56.0,
            &fonts.regular_face,
            fonts.regular_upem,
            8.0,
        );
        assert!(wrapped.len() >= 3);
        Ok(())
    })
    .expect("wrap_and_shape succeeds");
}
