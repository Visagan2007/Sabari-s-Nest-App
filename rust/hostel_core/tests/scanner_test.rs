use hostel_core::api::scanner::{decode_bgra_frame, decode_luma_frame, ScanCropRect};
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

#[tokio::test]
async fn decodes_qr_code_with_row_stride_padding() {
    let payload = "SN2.eyJ2IjoyLCJraW5kIjoib3V0cGFzcyJ9.sample-sig";
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::QR_CODE, payload, 320, 320, 16);

    let decoded = decode_luma_frame(luma, width, height, stride)
        .await
        .expect("valid padded QR frame should not error")
        .expect("expected QR code to be decoded");

    assert_eq!(decoded.format, "qr");
    assert_eq!(decoded.raw_text, payload);
}

#[tokio::test]
async fn decodes_tightly_packed_qr_code_without_padding() {
    let payload = "SN2.tight.sig";
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::QR_CODE, payload, 280, 280, 0);
    assert_eq!(stride, width);

    let decoded = decode_luma_frame(luma, width, height, stride)
        .await
        .expect("tight QR frame should not error")
        .expect("expected tight QR code to be decoded");

    assert_eq!(decoded.format, "qr");
    assert_eq!(decoded.raw_text, payload);
}

#[tokio::test]
async fn decodes_code_128_with_row_stride_padding() {
    let payload = "OUT-48219A3C";
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::CODE_128, payload, 360, 120, 16);

    let decoded = decode_luma_frame(luma, width, height, stride)
        .await
        .expect("valid padded Code-128 frame should not error")
        .expect("expected Code-128 barcode to be decoded");

    assert_eq!(decoded.format, "code_128");
    assert_eq!(decoded.raw_text, payload);
}

#[tokio::test]
async fn returns_none_for_blank_and_noisy_frames() {
    let width = 160u32;
    let height = 120u32;
    let stride = width + 16;

    let blank = vec![240u8; (stride * height) as usize];
    assert_eq!(
        decode_luma_frame(blank, width, height, stride).await,
        Ok(None)
    );

    let mut state = 0x1234_5678u32;
    let noisy: Vec<u8> = (0..(stride * height))
        .map(|_| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 24) as u8
        })
        .collect();
    assert_eq!(
        decode_luma_frame(noisy, width, height, stride).await,
        Ok(None)
    );
}

#[tokio::test]
async fn rejects_invalid_dimensions_stride_and_short_buffers() {
    // 0x0 and zero width/height
    assert!(decode_luma_frame(vec![], 0, 0, 0).await.is_err());
    assert!(decode_luma_frame(vec![0; 16], 0, 4, 4).await.is_err());
    assert!(decode_luma_frame(vec![0; 16], 4, 0, 4).await.is_err());

    // Excessively huge dimensions
    assert!(decode_luma_frame(vec![0; 16], 4097, 4, 4097).await.is_err());
    assert!(decode_luma_frame(vec![0; 16], 4, 4097, 4).await.is_err());

    // Stride smaller than width
    assert!(decode_luma_frame(vec![0; 100], 16, 4, 15).await.is_err());

    // Buffer shorter than (height - 1) * row_stride + width
    let short = vec![255u8; 3 * 32 + 15];
    assert!(decode_luma_frame(short, 16, 4, 32).await.is_err());

    // Exact minimum length without trailing padding on last row succeeds
    let exact_last_row = vec![255u8; 3 * 32 + 16];
    assert_eq!(decode_luma_frame(exact_last_row, 16, 4, 32).await, Ok(None));
}

#[tokio::test]
async fn ignores_unsupported_barcode_formats() {
    let payload = "123456789012"; // EAN-13 payload
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::EAN_13, payload, 300, 120, 16);

    assert_eq!(
        decode_luma_frame(luma, width, height, stride).await,
        Ok(None)
    );
}

fn render_bgra_with_margin_and_stride(
    format: BarcodeFormat,
    payload: &str,
    target_w: i32,
    target_h: i32,
    margin: u32,
    padding_bytes: usize,
) -> (Vec<u8>, u32, u32, u32) {
    let writer = MultiFormatWriter;
    let matrix = writer
        .encode(payload, &format, target_w, target_h)
        .expect("encode barcode matrix");
    let qr_w = matrix.getWidth();
    let qr_h = matrix.getHeight();
    let width = qr_w + margin * 2;
    let height = qr_h + margin * 2;
    let row_bytes = width as usize * 4;
    let row_stride = row_bytes + padding_bytes;

    let mut buffer = vec![0xFFu8; row_stride * height as usize];
    for y in 0..height {
        let row_start = y as usize * row_stride;
        for x in 0..width {
            let inside_qr = x >= margin && x < margin + qr_w && y >= margin && y < margin + qr_h;
            let is_dark = inside_qr && matrix.get(x - margin, y - margin);
            let offset = row_start + x as usize * 4;
            if is_dark {
                // Non-zero alpha to verify decoder reads B, G, R and ignores A.
                buffer[offset] = 0; // B
                buffer[offset + 1] = 0; // G
                buffer[offset + 2] = 0; // R
                buffer[offset + 3] = 255; // A
            } else {
                // Alpha = 0 ensures decoder does not treat A as brightness/luma.
                buffer[offset] = 255; // B
                buffer[offset + 1] = 255; // G
                buffer[offset + 2] = 255; // R
                buffer[offset + 3] = 0; // A
            }
        }
        // Fill stride padding with garbage to verify the decoder skips it.
        for pad in 0..padding_bytes {
            buffer[row_start + row_bytes + pad] = ((y as usize + pad * 7) % 251) as u8;
        }
    }

    (buffer, width, height, row_stride as u32)
}

#[tokio::test]
async fn decodes_stride_padded_bgra8888_qr_frame_with_optional_crop() {
    let payload = "SN2.eyJ2IjoyLCJraW5kIjoib3V0cGFzcyJ9.bgra-sig";
    let margin = 24u32;
    let (bgra, width, height, stride) =
        render_bgra_with_margin_and_stride(BarcodeFormat::QR_CODE, payload, 280, 280, margin, 32);
    assert_eq!(stride, width * 4 + 32);

    let full = decode_bgra_frame(bgra.clone(), width, height, stride, None)
        .await
        .expect("valid padded BGRA frame should not error")
        .expect("expected QR code to be decoded from full BGRA frame");
    assert_eq!(full.format, "qr");
    assert_eq!(full.raw_text, payload);

    let crop = ScanCropRect {
        left: 12,
        top: 12,
        width: width - 24,
        height: height - 24,
    };
    let cropped = decode_bgra_frame(bgra.clone(), width, height, stride, Some(crop))
        .await
        .expect("valid cropped BGRA frame should not error")
        .expect("expected QR code to be decoded from centered ROI");
    assert_eq!(cropped.format, "qr");
    assert_eq!(cropped.raw_text, payload);

    // Cropping only the blank corner margin should miss the QR code.
    let corner_crop = ScanCropRect {
        left: 0,
        top: 0,
        width: margin,
        height: margin,
    };
    assert_eq!(
        decode_bgra_frame(bgra, width, height, stride, Some(corner_crop)).await,
        Ok(None)
    );
}

#[tokio::test]
async fn rejects_invalid_bgra_stride_crop_and_truncated_buffer() {
    // Zero and oversized dimensions.
    assert!(decode_bgra_frame(vec![], 0, 0, 0, None).await.is_err());
    assert!(decode_bgra_frame(vec![0; 64], 0, 4, 16, None)
        .await
        .is_err());
    assert!(decode_bgra_frame(vec![0; 64], 4, 0, 16, None)
        .await
        .is_err());
    assert!(decode_bgra_frame(vec![0; 64], 4097, 4, 4097 * 4, None)
        .await
        .is_err());
    assert!(decode_bgra_frame(vec![0; 64], 4, 4097, 16, None)
        .await
        .is_err());

    // Stride smaller than width * 4.
    assert!(decode_bgra_frame(vec![0; 512], 16, 4, 63, None)
        .await
        .is_err());
    assert!(decode_bgra_frame(vec![0; 512], 16, 4, 16, None)
        .await
        .is_err());

    // Crop out of bounds, zero-sized, or overflowing.
    let valid_buf = vec![255u8; 4 * 80];
    assert!(decode_bgra_frame(
        valid_buf.clone(),
        16,
        4,
        80,
        Some(ScanCropRect {
            left: 10,
            top: 0,
            width: 7,
            height: 4,
        }),
    )
    .await
    .is_err());
    assert!(decode_bgra_frame(
        valid_buf.clone(),
        16,
        4,
        80,
        Some(ScanCropRect {
            left: 0,
            top: 2,
            width: 16,
            height: 3,
        }),
    )
    .await
    .is_err());
    assert!(decode_bgra_frame(
        valid_buf.clone(),
        16,
        4,
        80,
        Some(ScanCropRect {
            left: 0,
            top: 0,
            width: 0,
            height: 4,
        }),
    )
    .await
    .is_err());
    assert!(decode_bgra_frame(
        valid_buf.clone(),
        16,
        4,
        80,
        Some(ScanCropRect {
            left: 0,
            top: 0,
            width: 4,
            height: 0,
        }),
    )
    .await
    .is_err());
    assert!(decode_bgra_frame(
        valid_buf.clone(),
        16,
        4,
        80,
        Some(ScanCropRect {
            left: u32::MAX,
            top: 0,
            width: 1,
            height: 1,
        }),
    )
    .await
    .is_err());
    assert!(decode_bgra_frame(
        valid_buf,
        16,
        4,
        80,
        Some(ScanCropRect {
            left: 0,
            top: u32::MAX,
            width: 1,
            height: 1,
        }),
    )
    .await
    .is_err());

    // Buffer shorter than (height - 1) * row_stride + width * 4.
    let short = vec![255u8; 3 * 80 + 63];
    assert!(decode_bgra_frame(short, 16, 4, 80, None).await.is_err());

    // Exact minimum length without trailing padding on last row succeeds.
    let exact_last_row = vec![255u8; 3 * 80 + 64];
    assert_eq!(
        decode_bgra_frame(exact_last_row, 16, 4, 80, None).await,
        Ok(None)
    );
}

#[tokio::test]
async fn repeated_miss_and_decode_passes_reuse_cached_hints_cleanly() {
    let blank = vec![255u8; 64 * 64];
    for _ in 0..4 {
        assert_eq!(decode_luma_frame(blank.clone(), 64, 64, 64).await, Ok(None));
    }

    let payload = "SN2.reuse.hints.ok";
    let (luma, width, height, stride) =
        render_with_stride(BarcodeFormat::QR_CODE, payload, 260, 260, 8);
    let decoded = decode_luma_frame(luma, width, height, stride)
        .await
        .expect("QR decode after misses should not error")
        .expect("QR code should decode");
    assert_eq!(decoded.format, "qr");
    assert_eq!(decoded.raw_text, payload);
}
