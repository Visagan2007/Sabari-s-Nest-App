use std::collections::HashSet;
use std::sync::atomic::{AtomicU64, Ordering};

use rxing::common::HybridBinarizer;
use rxing::{
    BarcodeFormat, BinaryBitmap, DecodeHints, Luma8LuminanceSource, MultiFormatReader, Reader,
};

const MAX_FRAME_DIMENSION: u32 = 4096;
const MAX_FRAME_BYTES: usize = 16 * 1024 * 1024;
const TRY_HARDER_INTERVAL: u64 = 3;

static MISS_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Barcode payload decoded from an 8-bit grayscale camera frame.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DecodedBarcodeFrame {
    /// Strictly `"qr"` or `"code_128"`.
    pub format: String,
    pub raw_text: String,
}

fn map_supported_format(format: &BarcodeFormat) -> Option<&'static str> {
    match format {
        BarcodeFormat::QR_CODE => Some("qr"),
        BarcodeFormat::CODE_128 => Some("code_128"),
        _ => None,
    }
}

fn pack_luma_rows(
    mut luma_bytes: Vec<u8>,
    width: usize,
    height: usize,
    row_stride: usize,
) -> Result<Vec<u8>, String> {
    let packed_len = width
        .checked_mul(height)
        .ok_or_else(|| "Frame buffer size overflow".to_string())?;
    if row_stride == width {
        luma_bytes.truncate(packed_len);
        return Ok(luma_bytes);
    }

    let mut packed = Vec::with_capacity(packed_len);
    for row in 0..height {
        let start = row
            .checked_mul(row_stride)
            .ok_or_else(|| "Frame row offset overflow".to_string())?;
        let end = start
            .checked_add(width)
            .ok_or_else(|| "Frame row end overflow".to_string())?;
        let slice = luma_bytes
            .get(start..end)
            .ok_or_else(|| "Frame buffer shorter than required row slice".to_string())?;
        packed.extend_from_slice(slice);
    }
    Ok(packed)
}

fn decode_with_hints(
    bitmap: &mut BinaryBitmap<HybridBinarizer<Luma8LuminanceSource>>,
    try_harder: bool,
) -> Option<DecodedBarcodeFrame> {
    let mut reader = MultiFormatReader::default();
    let hints = DecodeHints {
        PossibleFormats: Some(HashSet::from([
            BarcodeFormat::QR_CODE,
            BarcodeFormat::CODE_128,
        ])),
        TryHarder: Some(try_harder),
        ..DecodeHints::default()
    };

    let result = reader.decode_with_hints(bitmap, &hints).ok()?;
    let format = map_supported_format(result.getBarcodeFormat())?;
    let raw_text = result.getText().to_string();
    if raw_text.is_empty() {
        return None;
    }

    Some(DecodedBarcodeFrame {
        format: format.to_string(),
        raw_text,
    })
}

/// Decodes a QR Code or Code-128 barcode directly from an 8-bit luma camera plane.
///
/// Handles padded camera rows (`row_stride > width`) without copying when rows
/// are already tightly packed (`row_stride == width`). Returns `Ok(None)` when a
/// valid frame contains no supported barcode.
pub fn decode_luma_frame(
    luma_bytes: Vec<u8>,
    width: u32,
    height: u32,
    row_stride: u32,
) -> Result<Option<DecodedBarcodeFrame>, String> {
    if width == 0 || height == 0 {
        return Err("Frame dimensions must be greater than zero".to_string());
    }
    if width > MAX_FRAME_DIMENSION || height > MAX_FRAME_DIMENSION {
        return Err(format!(
            "Frame dimensions exceed maximum supported size of {MAX_FRAME_DIMENSION}"
        ));
    }
    if row_stride < width {
        return Err("Row stride must be greater than or equal to frame width".to_string());
    }
    if luma_bytes.len() > MAX_FRAME_BYTES {
        return Err(format!(
            "Frame buffer exceeds maximum supported size of {MAX_FRAME_BYTES} bytes"
        ));
    }

    let w = usize::try_from(width).map_err(|_| "Frame width overflow".to_string())?;
    let h = usize::try_from(height).map_err(|_| "Frame height overflow".to_string())?;
    let stride = usize::try_from(row_stride).map_err(|_| "Row stride overflow".to_string())?;
    let min_required = (h - 1)
        .checked_mul(stride)
        .and_then(|offset| offset.checked_add(w))
        .ok_or_else(|| "Frame buffer size overflow".to_string())?;
    if luma_bytes.len() < min_required {
        return Err(
            "Frame buffer is shorter than required by frame dimensions and row stride".to_string(),
        );
    }

    let packed = pack_luma_rows(luma_bytes, w, h, stride)?;
    let source = Luma8LuminanceSource::new(packed, width, height)
        .map_err(|err| format!("Invalid luminance frame: {err}"))?;
    let binarizer = HybridBinarizer::new(source);
    let mut bitmap = BinaryBitmap::new(binarizer);

    if let Some(decoded) = decode_with_hints(&mut bitmap, false) {
        return Ok(Some(decoded));
    }

    let miss_index = MISS_COUNTER.fetch_add(1, Ordering::Relaxed);
    if miss_index.is_multiple_of(TRY_HARDER_INTERVAL) {
        if let Some(decoded) = decode_with_hints(&mut bitmap, true) {
            return Ok(Some(decoded));
        }
    }

    Ok(None)
}
