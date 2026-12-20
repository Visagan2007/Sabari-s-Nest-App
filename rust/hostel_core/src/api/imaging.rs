use std::collections::HashMap;
use std::io::Cursor;

use color_quant::NeuQuant;
use image::imageops::FilterType;
use image::{ImageReader, Limits};
use oxipng::{BitDepth, ColorType, Options, RawImage, StripChunks, RGBA8};

const MIN_MAX_DIMENSION: u32 = 64;
const MAX_MAX_DIMENSION: u32 = 1024;
const MAX_INPUT_BYTES: usize = 16 * 1024 * 1024;
const MAX_DECODE_WIDTH: u32 = 4096;
const MAX_DECODE_HEIGHT: u32 = 4096;
const MAX_DECODE_ALLOC_BYTES: u64 = 64 * 1024 * 1024;
const MAX_PALETTE_COLORS: usize = 256;
const NEUQUANT_SAMPLE_FACTOR: i32 = 10;

fn decode_limits() -> Limits {
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_DECODE_WIDTH);
    limits.max_image_height = Some(MAX_DECODE_HEIGHT);
    limits.max_alloc = Some(MAX_DECODE_ALLOC_BYTES);
    limits
}

fn try_exact_palette(rgba: &[u8]) -> Option<(Vec<RGBA8>, Vec<u8>)> {
    let mut color_to_index: HashMap<[u8; 4], u8> = HashMap::new();
    let mut palette: Vec<RGBA8> = Vec::new();
    let mut indices = Vec::with_capacity(rgba.len() / 4);

    for &key in rgba.as_chunks::<4>().0 {
        let idx = if let Some(&existing) = color_to_index.get(&key) {
            existing
        } else {
            if palette.len() >= MAX_PALETTE_COLORS {
                return None;
            }
            let next_idx = u8::try_from(palette.len()).ok()?;
            palette.push(RGBA8::new(key[0], key[1], key[2], key[3]));
            color_to_index.insert(key, next_idx);
            next_idx
        };
        indices.push(idx);
    }

    Some((palette, indices))
}

fn quantize_rgba(rgba: &[u8]) -> (Vec<RGBA8>, Vec<u8>) {
    if let Some(exact) = try_exact_palette(rgba) {
        return exact;
    }

    let has_alpha = rgba.as_chunks::<4>().0.iter().any(|px| px[3] < 255);
    let nq = NeuQuant::new(NEUQUANT_SAMPLE_FACTOR, MAX_PALETTE_COLORS, rgba);
    let palette = nq
        .color_map_rgba()
        .as_chunks::<4>()
        .0
        .iter()
        .map(|c| RGBA8::new(c[0], c[1], c[2], if has_alpha { c[3] } else { 255 }))
        .collect();
    let indices = rgba
        .as_chunks::<4>()
        .0
        .iter()
        .map(|px| nq.index_of(px) as u8)
        .collect();
    (palette, indices)
}

/// Downscales an image preserving aspect ratio (with Lanczos3), quantizes it to
/// a <=256-color indexed palette, and optimizes the resulting PNG with `oxipng`.
///
/// Output is always a valid PNG so existing `storage.objects` `*_avatar.png`
/// RLS policies continue to apply unchanged.
pub fn optimize_avatar_png(raw_bytes: Vec<u8>, max_dimension: u32) -> Result<Vec<u8>, String> {
    if raw_bytes.is_empty() {
        return Err("Avatar image bytes cannot be empty.".to_string());
    }
    if raw_bytes.len() > MAX_INPUT_BYTES {
        return Err(format!(
            "Avatar image input ({} bytes) exceeds maximum allowed size ({MAX_INPUT_BYTES} bytes).",
            raw_bytes.len()
        ));
    }
    if !(MIN_MAX_DIMENSION..=MAX_MAX_DIMENSION).contains(&max_dimension) {
        return Err(format!(
            "max_dimension must be within {MIN_MAX_DIMENSION}..={MAX_MAX_DIMENSION}, got {max_dimension}."
        ));
    }

    let mut header_reader = ImageReader::new(Cursor::new(&raw_bytes))
        .with_guessed_format()
        .map_err(|err| format!("Failed to detect avatar image format: {err}"))?;
    header_reader.limits(decode_limits());
    let (src_width, src_height) = header_reader
        .into_dimensions()
        .map_err(|err| format!("Invalid or unsupported avatar image: {err}"))?;

    if src_width == 0 || src_height == 0 {
        return Err("Avatar image dimensions must be greater than 0x0.".to_string());
    }
    if src_width > MAX_DECODE_WIDTH || src_height > MAX_DECODE_HEIGHT {
        return Err(format!(
            "Avatar image dimensions {src_width}x{src_height} exceed safe decode limit {MAX_DECODE_WIDTH}x{MAX_DECODE_HEIGHT}."
        ));
    }

    let mut reader = ImageReader::new(Cursor::new(&raw_bytes))
        .with_guessed_format()
        .map_err(|err| format!("Failed to detect avatar image format: {err}"))?;
    reader.limits(decode_limits());
    let decoded = reader
        .decode()
        .map_err(|err| format!("Failed to decode avatar image: {err}"))?;

    let resized = if decoded.width() > max_dimension || decoded.height() > max_dimension {
        decoded.resize(max_dimension, max_dimension, FilterType::Lanczos3)
    } else {
        decoded
    };

    let rgba_image = resized.to_rgba8();
    let (out_width, out_height) = rgba_image.dimensions();
    if out_width == 0 || out_height == 0 {
        return Err("Resized avatar image dimensions must be greater than 0x0.".to_string());
    }

    let (palette, indices) = quantize_rgba(rgba_image.as_raw());
    let raw_image = RawImage::new(
        out_width,
        out_height,
        ColorType::Indexed { palette },
        BitDepth::Eight,
        indices,
    )
    .map_err(|err| format!("Failed to construct indexed PNG buffer: {err}"))?;

    let mut opts = Options::from_preset(2);
    opts.strip = StripChunks::Safe;

    raw_image
        .create_optimized_png(&opts)
        .map_err(|err| format!("Failed to optimize avatar PNG: {err}"))
}
