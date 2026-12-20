use hostel_core::api::scanner::decode_luma_frame;
use rxing::BarcodeFormat;
use rxing::MultiFormatWriter;
use rxing::Writer;

fn render_with_stride(
    format: BarcodeFormat,
    payload: &str,
    target_w: i32,
    target_h: i32,
    padding_right: usize,
) -> (Vec<u8>, u32, u32, u32) {
    let writer = MultiFormatWriter;
    let matrix = writer
        .encode(payload, &format, target_w, target_h)
        .expect("encode barcode matrix");
    let width = matrix.getWidth();
    let height = matrix.getHeight();
    let row_stride = width as usize + padding_right;

    let mut buffer = vec![128u8; row_stride * height as usize];
    for y in 0..height {
        for x in 0..width {
            let luma = if matrix.get(x, y) { 0u8 } else { 255u8 };
            buffer[y as usize * row_stride + x as usize] = luma;
        }
        // Fill stride padding with alternating garbage to verify the decoder skips it.
        for pad in 0..padding_right {
            buffer[y as usize * row_stride + width as usize + pad] = ((y + pad as u32) % 255) as u8;
        }
    }

    (buffer, width, height, row_stride as u32)
}

#[test]
fn decodes_qr_code_with_row_stride_padding() {
    let payload = "SN2.eyJ2IjoyLCJraW5kIjoib3V0cGFzcyJ9.sample-sig";
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::QR_CODE, payload, 320, 320, 16);

    let decoded = decode_luma_frame(luma, width, height, stride)
        .expect("valid padded QR frame should not error")
        .expect("expected QR code to be decoded");

    assert_eq!(decoded.format, "qr");
    assert_eq!(decoded.raw_text, payload);
}

#[test]
fn decodes_tightly_packed_qr_code_without_padding() {
    let payload = "SN2.tight.sig";
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::QR_CODE, payload, 280, 280, 0);
    assert_eq!(stride, width);

    let decoded = decode_luma_frame(luma, width, height, stride)
        .expect("tight QR frame should not error")
        .expect("expected tight QR code to be decoded");

    assert_eq!(decoded.format, "qr");
    assert_eq!(decoded.raw_text, payload);
}

#[test]
fn decodes_code_128_with_row_stride_padding() {
    let payload = "OUT-48219A3C";
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::CODE_128, payload, 360, 120, 16);

    let decoded = decode_luma_frame(luma, width, height, stride)
        .expect("valid padded Code-128 frame should not error")
        .expect("expected Code-128 barcode to be decoded");

    assert_eq!(decoded.format, "code_128");
    assert_eq!(decoded.raw_text, payload);
}

#[test]
fn returns_none_for_blank_and_noisy_frames() {
    let width = 160u32;
    let height = 120u32;
    let stride = width + 16;

    let blank = vec![240u8; (stride * height) as usize];
    assert_eq!(decode_luma_frame(blank, width, height, stride), Ok(None));

    let mut state = 0x1234_5678u32;
    let noisy: Vec<u8> = (0..(stride * height))
        .map(|_| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 24) as u8
        })
        .collect();
    assert_eq!(decode_luma_frame(noisy, width, height, stride), Ok(None));
}

#[test]
fn rejects_invalid_dimensions_stride_and_short_buffers() {
    // 0x0 and zero width/height
    assert!(decode_luma_frame(vec![], 0, 0, 0).is_err());
    assert!(decode_luma_frame(vec![0; 16], 0, 4, 4).is_err());
    assert!(decode_luma_frame(vec![0; 16], 4, 0, 4).is_err());

    // Excessively huge dimensions
    assert!(decode_luma_frame(vec![0; 16], 4097, 4, 4097).is_err());
    assert!(decode_luma_frame(vec![0; 16], 4, 4097, 4).is_err());

    // Stride smaller than width
    assert!(decode_luma_frame(vec![0; 100], 16, 4, 15).is_err());

    // Buffer shorter than (height - 1) * row_stride + width
    let short = vec![255u8; 3 * 32 + 15];
    assert!(decode_luma_frame(short, 16, 4, 32).is_err());

    // Exact minimum length without trailing padding on last row succeeds
    let exact_last_row = vec![255u8; 3 * 32 + 16];
    assert_eq!(decode_luma_frame(exact_last_row, 16, 4, 32), Ok(None));
}

#[test]
fn ignores_unsupported_barcode_formats() {
    let payload = "123456789012"; // EAN-13 payload
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::EAN_13, payload, 300, 120, 16);

    assert_eq!(decode_luma_frame(luma, width, height, stride), Ok(None));
}
