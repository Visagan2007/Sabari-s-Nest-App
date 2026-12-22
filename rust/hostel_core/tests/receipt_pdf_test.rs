use std::io::Read;
use std::path::PathBuf;

use flate2::read::ZlibDecoder;
use hostel_core::api::receipt_pdf::build_receipt_pdf;
use serde_json::json;

fn load_font(name: &str) -> Vec<u8> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../assets/fonts")
        .join(name);
    std::fs::read(&path).unwrap_or_else(|err| panic!("failed to read {}: {err}", path.display()))
}

fn decoded_pdf_streams(pdf: &[u8]) -> Vec<String> {
    let mut streams = Vec::new();
    let stream_marker = b"stream";
    let endstream_marker = b"endstream";
    let mut cursor = 0usize;

    while let Some(rel_start) = pdf[cursor..]
        .windows(stream_marker.len())
        .position(|w| w == stream_marker)
    {
        let start = cursor + rel_start + stream_marker.len();
        let data_start = if pdf.get(start) == Some(&b'\n') {
            start + 1
        } else if pdf.get(start..start + 2) == Some(b"\r\n") {
            start + 2
        } else {
            cursor = start;
            continue;
        };

        let Some(rel_end) = pdf[data_start..]
            .windows(endstream_marker.len())
            .position(|w| w == endstream_marker)
        else {
            break;
        };
        let mut data_end = data_start + rel_end;
        if data_end > data_start && pdf[data_end - 1] == b'\n' {
            data_end -= 1;
        }
        if data_end > data_start && pdf[data_end - 1] == b'\r' {
            data_end -= 1;
        }
        let raw = &pdf[data_start..data_end];
        let mut decoder = ZlibDecoder::new(raw);
        let mut out = Vec::new();
        if decoder.read_to_end(&mut out).is_ok() {
            streams.push(String::from_utf8_lossy(&out).into_owned());
        } else {
            streams.push(String::from_utf8_lossy(raw).into_owned());
        }
        cursor = data_start + rel_end + endstream_marker.len();
    }
    streams
}

fn filled_rect_and_draw_counts(streams: &[String]) -> (usize, usize) {
    let mut rect_count = 0usize;
    let mut draw_count = 0usize;
    for stream in streams {
        if stream.contains("beginbfchar") || stream.contains("beginbfrange") {
            continue;
        }
        let mut in_text = false;
        let mut pending_subpaths = 0usize;
        for token in stream.split_whitespace() {
            match token {
                "BT" => in_text = true,
                "ET" => in_text = false,
                _ if in_text => {}
                "re" | "h" => pending_subpaths += 1,
                "f" | "F" | "f*" | "B" | "B*" | "b" | "b*" => {
                    if pending_subpaths > 0 {
                        rect_count += pending_subpaths;
                        draw_count += 1;
                        pending_subpaths = 0;
                    }
                }
                "S" | "s" | "n" => pending_subpaths = 0,
                _ => {}
            }
        }
    }
    (rect_count, draw_count)
}

fn count_filled_rect_ops(streams: &[String]) -> usize {
    filled_rect_and_draw_counts(streams).0
}

fn paid_itemized_payload() -> serde_json::Value {
    json!({
        "title": "Official Rent Receipt",
        "receipt_number": "INV-PAID-001",
        "issued": "15 Oct 2026",
        "status_label": "PAID",
        "is_paid": true,
        "hostel_name": "Sabari's Nest Hostel",
        "payee_name": "Sabari's Nest Management",
        "upi_id": "sabarisnest@upi",
        "ifsc": "HDFC0001234",
        "bank_branch": "Chennai Main",
        "resident_name": "Asha Rao",
        "room_bed_label": "Room 101 / Bed A",
        "month_year": "September 2026",
        "due_date_text": "07 Sep 2026",
        "has_breakdown": true,
        "room_rent_text": "₹6,500",
        "mess_charges_text": "₹2,000",
        "consolidated_amount_text": "₹8,500",
        "amount_received_text": "₹8,500",
        "total_label": "Total paid",
        "total_value_text": "₹8,500",
        "qr_data": null
    })
}

fn overdue_consolidated_payload() -> serde_json::Value {
    json!({
        "title": "Rent Invoice",
        "receipt_number": "INV-OVER-002",
        "issued": "15 Oct 2026",
        "status_label": "OVERDUE",
        "is_paid": false,
        "hostel_name": "Sabari's Nest Hostel",
        "payee_name": "Sabari's Nest Management",
        "upi_id": "sabarisnest@upi",
        "ifsc": "HDFC0001234",
        "bank_branch": "Chennai Main",
        "resident_name": "Vikram Subramanian",
        "room_bed_label": "Room 204 / Bed B",
        "month_year": "October 2026",
        "due_date_text": "05 Oct 2026",
        "has_breakdown": false,
        "room_rent_text": null,
        "mess_charges_text": null,
        "consolidated_amount_text": "₹9,000",
        "amount_received_text": "₹1,000",
        "total_label": "Balance due",
        "total_value_text": "₹8,000",
        "qr_data": "upi://pay?pa=sabarisnest@upi&pn=Sabari%27s%20Nest&am=8000.00&cu=INR&tn=Rent%20October%202026&tr=INV-OVER-002"
    })
}

#[tokio::test]
async fn paid_itemized_receipt_embeds_noto_rupees_and_omits_qr_geometry() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");

    let pdf = build_receipt_pdf(paid_itemized_payload().to_string(), regular, bold)
        .await
        .expect("paid receipt PDF should build cleanly");

    assert!(pdf.starts_with(b"%PDF-"), "PDF must start with %PDF-");
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"), "PDF must end with %%EOF");

    let raw_text = String::from_utf8_lossy(&pdf);
    assert!(raw_text.contains("/FontFile2"), "must embed TrueType fonts");
    assert!(raw_text.contains("NotoSans-Regular"));
    assert!(raw_text.contains("NotoSans-Bold"));

    let streams = decoded_pdf_streams(&pdf);
    let unicode_maps: Vec<&String> = streams
        .iter()
        .filter(|s| s.contains("beginbfchar"))
        .collect();
    assert_eq!(
        unicode_maps.len(),
        2,
        "expected ToUnicode CMaps for both Regular and Bold fonts"
    );
    assert!(
        unicode_maps.iter().all(|s| s.contains("<20B9>")),
        "both Regular and Bold ToUnicode CMaps must map U+20B9 (₹)"
    );

    let rect_ops = count_filled_rect_ops(&streams);
    assert_eq!(
        rect_ops, 0,
        "paid receipt with qr_data: null must omit QR vector geometry, got {rect_ops} filled rects"
    );
}

#[tokio::test]
async fn overdue_consolidated_invoice_embeds_qr_vector_geometry() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");

    let pdf = build_receipt_pdf(overdue_consolidated_payload().to_string(), regular, bold)
        .await
        .expect("overdue invoice PDF should build cleanly");

    assert!(pdf.starts_with(b"%PDF-"));
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"));

    let raw_text = String::from_utf8_lossy(&pdf);
    assert!(raw_text.contains("/FontFile2"));

    let streams = decoded_pdf_streams(&pdf);
    let unicode_maps: Vec<&String> = streams
        .iter()
        .filter(|s| s.contains("beginbfchar"))
        .collect();
    assert_eq!(unicode_maps.len(), 2);
    assert!(unicode_maps.iter().all(|s| s.contains("<20B9>")));

    let (rect_ops, fill_draws) = filled_rect_and_draw_counts(&streams);
    assert!(
        rect_ops > 20,
        "overdue invoice with qr_data must emit vector QR rectangles, got {rect_ops}"
    );
    assert_eq!(
        fill_draws, 2,
        "QR geometry should emit 1 background fill + 1 compound dark path draw, got {fill_draws}"
    );
}

#[tokio::test]
async fn partial_and_due_receipts_render_cleanly() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");

    for (status, qr) in [
        ("PARTIAL", Some("upi://pay?pa=sabarisnest@upi&am=5000.00")),
        ("DUE", Some("upi://pay?pa=sabarisnest@upi&am=7000.00")),
    ] {
        let mut payload = overdue_consolidated_payload();
        payload["status_label"] = json!(status);
        payload["qr_data"] = json!(qr);
        let pdf = build_receipt_pdf(payload.to_string(), regular.clone(), bold.clone())
            .await
            .unwrap_or_else(|err| panic!("{status} receipt failed: {err}"));
        assert!(pdf.starts_with(b"%PDF-"));
        let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
        assert!(tail.contains("%%EOF"));
    }
}

#[tokio::test]
async fn paid_receipt_suppresses_non_null_qr_data_and_upi_prompt() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");

    let baseline_pdf = build_receipt_pdf(
        paid_itemized_payload().to_string(),
        regular.clone(),
        bold.clone(),
    )
    .await
    .expect("paid baseline receipt PDF should build cleanly");

    let mut paid_with_qr = paid_itemized_payload();
    paid_with_qr["qr_data"] =
        json!("upi://pay?pa=sabarisnest@upi&am=8500.00&cu=INR&tn=Rent%20September%202026");

    let pdf = build_receipt_pdf(paid_with_qr.to_string(), regular, bold)
        .await
        .expect("paid receipt with non-null qr_data should build cleanly without QR");

    assert!(pdf.starts_with(b"%PDF-"));
    let tail = String::from_utf8_lossy(&pdf[pdf.len().saturating_sub(64)..]);
    assert!(tail.contains("%%EOF"));

    let streams = decoded_pdf_streams(&pdf);
    let baseline_streams = decoded_pdf_streams(&baseline_pdf);
    assert_eq!(
        count_filled_rect_ops(&streams),
        0,
        "paid receipt with non-null qr_data must emit zero filled QR rects"
    );
    let joined = streams.join("\n");
    assert!(
        !joined.contains("Scan with any UPI app to pay.") && !joined.contains("upi://"),
        "paid receipt must not emit UPI prompt text or URI"
    );
    assert_eq!(
        streams, baseline_streams,
        "paid receipt with non-null qr_data must render identically to qr_data: null"
    );
}

#[tokio::test]
async fn rejects_malformed_json_empty_fonts_corrupt_fonts_and_oversized_payloads() {
    let regular = load_font("NotoSans-Regular.ttf");
    let bold = load_font("NotoSans-Bold.ttf");
    let valid_json = paid_itemized_payload().to_string();

    assert!(
        build_receipt_pdf(String::new(), regular.clone(), bold.clone())
            .await
            .is_err()
    );
    assert!(
        build_receipt_pdf("{not-valid-json".to_string(), regular.clone(), bold.clone())
            .await
            .is_err()
    );
    assert!(
        build_receipt_pdf(valid_json.clone(), Vec::new(), bold.clone())
            .await
            .is_err()
    );
    assert!(
        build_receipt_pdf(valid_json.clone(), regular.clone(), Vec::new())
            .await
            .is_err()
    );
    assert!(
        build_receipt_pdf(valid_json.clone(), b"bad-ttf".to_vec(), bold.clone())
            .await
            .is_err()
    );
    assert!(
        build_receipt_pdf(valid_json.clone(), regular.clone(), vec![1, 2, 3, 4])
            .await
            .is_err()
    );

    let oversized_font = vec![0u8; (16 * 1024 * 1024) + 1];
    assert!(
        build_receipt_pdf(valid_json.clone(), oversized_font.clone(), bold.clone())
            .await
            .is_err(),
        "oversized regular font must be rejected before allocation/parsing"
    );
    assert!(
        build_receipt_pdf(valid_json, regular.clone(), oversized_font)
            .await
            .is_err(),
        "oversized bold font must be rejected before allocation/parsing"
    );

    let oversized = " ".repeat((256 * 1024) + 1);
    assert!(build_receipt_pdf(oversized, regular, bold).await.is_err());
}
