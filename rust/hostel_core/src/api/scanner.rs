use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::OnceLock;

use rxing::common::HybridBinarizer;
use rxing::oned::Code128Reader;
use rxing::qrcode::QRCodeReader;
use rxing::{BarcodeFormat, BinaryBitmap, DecodeHints, Luma8LuminanceSource, Reader};

const MAX_FRAME_DIMENSION: u32 = 4096;
const MAX_FRAME_BYTES: usize = 16 * 1024 * 1024;
const MAX_BGRA_FRAME_BYTES: usize = 64 * 1024 * 1024;
const TRY_HARDER_INTERVAL: u64 = 3;

static MISS_COUNTER: AtomicU64 = AtomicU64::new(0);
static FAST_HINTS: OnceLock<DecodeHints> = OnceLock::new();
static HARDER_HINTS: OnceLock<DecodeHints> = OnceLock::new();

fn cached_hints(try_harder: bool) -> &'static DecodeHints {
    if try_harder {
        HARDER_HINTS.get_or_init(|| DecodeHints {
            TryHarder: Some(true),
            ..DecodeHints::default()
        })
    } else {
        FAST_HINTS.get_or_init(|| DecodeHints {
            TryHarder: Some(false),
            ..DecodeHints::default()
        })
    }
}

/// Axis-aligned pixel crop rectangle within a camera frame.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ScanCropRect {
    pub left: u32,
    pub top: u32,
    pub width: u32,
    pub height: u32,
}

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
    qr_reader: &mut QRCodeReader,
    code128_reader: &mut Code128Reader,
    try_harder: bool,
) -> Option<DecodedBarcodeFrame> {
    let hints = cached_hints(try_harder);

    let result = qr_reader
        .decode_with_hints(bitmap, hints)
        .or_else(|_| code128_reader.decode_with_hints(bitmap, hints))
        .ok()?;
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

fn resolve_crop_bounds(
    frame_width: u32,
    frame_height: u32,
    crop: Option<ScanCropRect>,
) -> Result<(usize, usize, usize, usize), String> {
    let rect = match crop {
        Some(rect) => rect,
        None => {
            return Ok((
                0,
                0,
                usize::try_from(frame_width).map_err(|_| "Frame width overflow".to_string())?,
                usize::try_from(frame_height).map_err(|_| "Frame height overflow".to_string())?,
            ));
        }
    };
    if rect.width == 0 || rect.height == 0 {
        return Err("Crop rectangle dimensions must be greater than zero".to_string());
    }
    let right = rect
        .left
        .checked_add(rect.width)
        .ok_or_else(|| "Crop rectangle width overflow".to_string())?;
    let bottom = rect
        .top
        .checked_add(rect.height)
        .ok_or_else(|| "Crop rectangle height overflow".to_string())?;
    if right > frame_width || bottom > frame_height {
        return Err("Crop rectangle exceeds camera frame bounds".to_string());
    }

    let left = usize::try_from(rect.left).map_err(|_| "Crop left overflow".to_string())?;
    let top = usize::try_from(rect.top).map_err(|_| "Crop top overflow".to_string())?;
    let crop_w = usize::try_from(rect.width).map_err(|_| "Crop width overflow".to_string())?;
    let crop_h = usize::try_from(rect.height).map_err(|_| "Crop height overflow".to_string())?;
    Ok((left, top, crop_w, crop_h))
}

fn bgra_crop_to_luma(
    bgra_bytes: &[u8],
    row_stride: usize,
    left: usize,
    top: usize,
    crop_w: usize,
    crop_h: usize,
) -> Result<Vec<u8>, String> {
    let packed_len = crop_w
        .checked_mul(crop_h)
        .ok_or_else(|| "Cropped luma buffer size overflow".to_string())?;
    let mut luma = Vec::with_capacity(packed_len);
    let left_bytes = left
        .checked_mul(4)
        .ok_or_else(|| "Crop byte offset overflow".to_string())?;
    let crop_row_bytes = crop_w
        .checked_mul(4)
        .ok_or_else(|| "Crop row byte width overflow".to_string())?;

    for row in 0..crop_h {
        let src_row = top
            .checked_add(row)
            .ok_or_else(|| "Crop row index overflow".to_string())?;
        let start = src_row
            .checked_mul(row_stride)
            .and_then(|offset| offset.checked_add(left_bytes))
            .ok_or_else(|| "Frame row offset overflow".to_string())?;
        let end = start
            .checked_add(crop_row_bytes)
            .ok_or_else(|| "Frame row end overflow".to_string())?;
        let slice = bgra_bytes
            .get(start..end)
            .ok_or_else(|| "Frame buffer shorter than required row slice".to_string())?;
        for &[b, g, r, _] in slice.as_chunks::<4>().0 {
            luma.push(((77 * u32::from(r) + 150 * u32::from(g) + 29 * u32::from(b)) >> 8) as u8);
        }
    }

    Ok(luma)
}

fn decode_packed_luma(
    packed: Vec<u8>,
    width: u32,
    height: u32,
) -> Result<Option<DecodedBarcodeFrame>, String> {
    let source = Luma8LuminanceSource::new(packed, width, height)
        .map_err(|err| format!("Invalid luminance frame: {err}"))?;
    let binarizer = HybridBinarizer::new(source);
    let mut bitmap = BinaryBitmap::new(binarizer);
    let mut qr_reader = QRCodeReader;
    let mut code128_reader = Code128Reader;

    if let Some(decoded) =
        decode_with_hints(&mut bitmap, &mut qr_reader, &mut code128_reader, false)
    {
        return Ok(Some(decoded));
    }

    let miss_index = MISS_COUNTER.fetch_add(1, Ordering::Relaxed);
    if miss_index.is_multiple_of(TRY_HARDER_INTERVAL) {
        if let Some(decoded) =
            decode_with_hints(&mut bitmap, &mut qr_reader, &mut code128_reader, true)
        {
            return Ok(Some(decoded));
        }
    }

    Ok(None)
}

fn decode_luma_frame_sync(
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
    decode_packed_luma(packed, width, height)
}

/// Decodes a QR Code or Code-128 barcode directly from an 8-bit luma camera plane.
///
/// Handles padded camera rows (`row_stride > width`) without copying when rows
/// are already tightly packed (`row_stride == width`). Returns `Ok(None)` when a
/// valid frame contains no supported barcode.
pub async fn decode_luma_frame(
    luma_bytes: Vec<u8>,
    width: u32,
    height: u32,
    row_stride: u32,
) -> Result<Option<DecodedBarcodeFrame>, String> {
    crate::api::run_cpu_task(move || decode_luma_frame_sync(luma_bytes, width, height, row_stride))
        .await?
}

fn decode_bgra_frame_sync(
    bgra_bytes: Vec<u8>,
    width: u32,
    height: u32,
    row_stride: u32,
    crop: Option<ScanCropRect>,
) -> Result<Option<DecodedBarcodeFrame>, String> {
    if width == 0 || height == 0 {
        return Err("Frame dimensions must be greater than zero".to_string());
    }
    if width > MAX_FRAME_DIMENSION || height > MAX_FRAME_DIMENSION {
        return Err(format!(
            "Frame dimensions exceed maximum supported size of {MAX_FRAME_DIMENSION}"
        ));
    }
    if bgra_bytes.len() > MAX_BGRA_FRAME_BYTES {
        return Err(format!(
            "Frame buffer exceeds maximum supported size of {MAX_BGRA_FRAME_BYTES} bytes"
        ));
    }

    let w = usize::try_from(width).map_err(|_| "Frame width overflow".to_string())?;
    let h = usize::try_from(height).map_err(|_| "Frame height overflow".to_string())?;
    let row_bytes = w
        .checked_mul(4)
        .ok_or_else(|| "Frame row byte width overflow".to_string())?;
    let stride = usize::try_from(row_stride).map_err(|_| "Row stride overflow".to_string())?;
    if stride < row_bytes {
        return Err("Row stride must be greater than or equal to frame width * 4".to_string());
    }
    let min_required = (h - 1)
        .checked_mul(stride)
        .and_then(|offset| offset.checked_add(row_bytes))
        .ok_or_else(|| "Frame buffer size overflow".to_string())?;
    if bgra_bytes.len() < min_required {
        return Err(
            "Frame buffer is shorter than required by frame dimensions and row stride".to_string(),
        );
    }

    let (left, top, crop_w, crop_h) = resolve_crop_bounds(width, height, crop)?;
    let packed = bgra_crop_to_luma(&bgra_bytes, stride, left, top, crop_w, crop_h)?;
    let out_w = u32::try_from(crop_w).map_err(|_| "Crop width overflow".to_string())?;
    let out_h = u32::try_from(crop_h).map_err(|_| "Crop height overflow".to_string())?;
    decode_packed_luma(packed, out_w, out_h)
}

/// Decodes a QR Code or Code-128 barcode directly from a BGRA8888 camera frame.
///
/// Converts only pixels inside `crop` (or the entire frame when `None`) to
/// packed 8-bit Rec.601 luma while skipping row-stride padding and ignoring alpha.
/// Returns `Ok(None)` when a valid frame contains no supported barcode.
pub async fn decode_bgra_frame(
    bgra_bytes: Vec<u8>,
    width: u32,
    height: u32,
    row_stride: u32,
    crop: Option<ScanCropRect>,
) -> Result<Option<DecodedBarcodeFrame>, String> {
    crate::api::run_cpu_task(move || {
        decode_bgra_frame_sync(bgra_bytes, width, height, row_stride, crop)
    })
    .await?
}

#[cfg(test)]
mod tests {
    use super::bgra_crop_to_luma;

    #[test]
    fn converts_cropped_bgra_pixels_using_rec601_ignoring_alpha_and_padding() {
        // Row 0: [garbage], [garbage], stride pad (4 bytes)
        // Row 1: [garbage], [B=0,G=100,R=200,A=0], [B=255,G=255,R=255,A=255], pad (4 bytes)
        // Expected Rec.601: (77*200 + 150*100 + 29*0) >> 8 = 118, and 255.
        let bgra = vec![
            10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 0xAA, 0xBB, 0xCC, 0xDD, 1, 2, 3, 4,
            0, 100, 200, 0, 255, 255, 255, 255, 0xEE, 0xFF, 0x11, 0x22,
        ];
        let luma = bgra_crop_to_luma(&bgra, 16, 1, 1, 2, 1).expect("valid crop");
        assert_eq!(luma, vec![118, 255]);
    }
}
