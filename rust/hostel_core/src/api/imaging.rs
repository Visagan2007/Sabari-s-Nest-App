use std::collections::HashMap;
use std::io::Cursor;

use color_quant::NeuQuant;
use image::imageops::FilterType;
use image::{DynamicImage, ImageReader, Limits, RgbaImage};
#[cfg(not(target_arch = "wasm32"))]
use oxipng::{BitDepth, ColorType, Options, RawImage, StripChunks, RGBA8};

#[cfg(target_arch = "wasm32")]
#[derive(Clone, Copy)]
struct RgbaPixel([u8; 4]);

#[cfg(not(target_arch = "wasm32"))]
type PalettePixel = RGBA8;
#[cfg(target_arch = "wasm32")]
type PalettePixel = RgbaPixel;

#[inline]
fn palette_pixel(r: u8, g: u8, b: u8, a: u8) -> PalettePixel {
    #[cfg(not(target_arch = "wasm32"))]
    {
        RGBA8::new(r, g, b, a)
    }
    #[cfg(target_arch = "wasm32")]
    {
        RgbaPixel([r, g, b, a])
    }
}

#[cfg(any(test, target_arch = "wasm32"))]
#[inline]
fn pixel_rgba(pixel: PalettePixel) -> [u8; 4] {
    #[cfg(not(target_arch = "wasm32"))]
    {
        [pixel.r, pixel.g, pixel.b, pixel.a]
    }
    #[cfg(target_arch = "wasm32")]
    {
        pixel.0
    }
}

const MIN_MAX_DIMENSION: u32 = 64;
const MAX_MAX_DIMENSION: u32 = 1024;
const MIN_THUMB_DIMENSION: u32 = 32;
const MAX_INPUT_BYTES: usize = 16 * 1024 * 1024;
const MAX_DECODE_WIDTH: u32 = 4096;
const MAX_DECODE_HEIGHT: u32 = 4096;
const MAX_DECODE_ALLOC_BYTES: u64 = 64 * 1024 * 1024;
const MAX_PALETTE_COLORS: usize = 256;
const NEUQUANT_SAMPLE_FACTOR: i32 = 10;

/// Optimized full-resolution and list-thumbnail avatar PNG assets.
pub struct AvatarAssetPair {
    pub full_png: Vec<u8>,
    pub thumb_png: Vec<u8>,
}

fn decode_limits() -> Limits {
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_DECODE_WIDTH);
    limits.max_image_height = Some(MAX_DECODE_HEIGHT);
    limits.max_alloc = Some(MAX_DECODE_ALLOC_BYTES);
    limits
}

fn try_exact_palette(rgba: &[u8]) -> Option<(Vec<PalettePixel>, Vec<u8>)> {
    let mut color_to_index: HashMap<[u8; 4], u8> = HashMap::new();
    let mut palette: Vec<PalettePixel> = Vec::new();
    let mut indices = Vec::with_capacity(rgba.len() / 4);

    for &key in rgba.as_chunks::<4>().0 {
        let idx = if let Some(&existing) = color_to_index.get(&key) {
            existing
        } else {
            if palette.len() >= MAX_PALETTE_COLORS {
                return None;
            }
            let next_idx = u8::try_from(palette.len()).ok()?;
            palette.push(palette_pixel(key[0], key[1], key[2], key[3]));
            color_to_index.insert(key, next_idx);
            next_idx
        };
        indices.push(idx);
    }

    Some((palette, indices))
}

fn quantize_rgba(rgba: &[u8]) -> (Vec<PalettePixel>, Vec<u8>) {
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
        .map(|c| palette_pixel(c[0], c[1], c[2], if has_alpha { c[3] } else { 255 }))
        .collect();
    let indices = rgba
        .as_chunks::<4>()
        .0
        .iter()
        .map(|px| nq.index_of(px) as u8)
        .collect();
    (palette, indices)
}

fn validate_max_dimension(max_dimension: u32) -> Result<(), String> {
    if !(MIN_MAX_DIMENSION..=MAX_MAX_DIMENSION).contains(&max_dimension) {
        return Err(format!(
            "max_dimension must be within {MIN_MAX_DIMENSION}..={MAX_MAX_DIMENSION}, got {max_dimension}."
        ));
    }
    Ok(())
}

fn validate_pair_dimensions(max_dimension: u32, thumb_dimension: u32) -> Result<(), String> {
    validate_max_dimension(max_dimension)?;
    if !(MIN_THUMB_DIMENSION..=max_dimension).contains(&thumb_dimension) {
        return Err(format!(
            "thumb_dimension must be within {MIN_THUMB_DIMENSION}..={max_dimension}, got {thumb_dimension}."
        ));
    }
    Ok(())
}

fn decode_avatar_image(raw_bytes: &[u8]) -> Result<DynamicImage, String> {
    if raw_bytes.is_empty() {
        return Err("Avatar image bytes cannot be empty.".to_string());
    }
    if raw_bytes.len() > MAX_INPUT_BYTES {
        return Err(format!(
            "Avatar image input ({} bytes) exceeds maximum allowed size ({MAX_INPUT_BYTES} bytes).",
            raw_bytes.len()
        ));
    }

    let mut header_reader = ImageReader::new(Cursor::new(raw_bytes))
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

    let mut reader = ImageReader::new(Cursor::new(raw_bytes))
        .with_guessed_format()
        .map_err(|err| format!("Failed to detect avatar image format: {err}"))?;
    reader.limits(decode_limits());
    reader
        .decode()
        .map_err(|err| format!("Failed to decode avatar image: {err}"))
}

#[cfg(any(test, target_arch = "wasm32"))]
fn encode_indexed_png_pure_rust(
    width: u32,
    height: u32,
    palette: &[PalettePixel],
    indices: &[u8],
) -> Result<Vec<u8>, String> {
    let mut rgb = Vec::with_capacity(palette.len() * 3);
    let mut alpha = Vec::with_capacity(palette.len());
    let mut has_transparency = false;
    for &pixel in palette {
        let [r, g, b, a] = pixel_rgba(pixel);
        rgb.extend_from_slice(&[r, g, b]);
        alpha.push(a);
        if a < 255 {
            has_transparency = true;
        }
    }
    let mut output = Vec::new();
    let mut encoder = png::Encoder::new(&mut output, width, height);
    encoder.set_color(png::ColorType::Indexed);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.set_compression(png::Compression::High);
    encoder.set_palette(rgb);
    if has_transparency {
        encoder.set_trns(alpha);
    }
    let mut writer = encoder
        .write_header()
        .map_err(|err| format!("Failed to write indexed PNG header: {err}"))?;
    writer
        .write_image_data(indices)
        .map_err(|err| format!("Failed to encode indexed PNG data: {err}"))?;
    writer
        .finish()
        .map_err(|err| format!("Failed to finish indexed PNG stream: {err}"))?;
    Ok(output)
}

fn encode_resized_indexed_png(img: &DynamicImage, target_dim: u32) -> Result<Vec<u8>, String> {
    let rgba_image = if img.width() > target_dim || img.height() > target_dim {
        img.resize(target_dim, target_dim, FilterType::Lanczos3)
            .to_rgba8()
    } else {
        img.to_rgba8()
    };

    let (out_width, out_height) = rgba_image.dimensions();
    if out_width == 0 || out_height == 0 {
        return Err("Resized avatar image dimensions must be greater than 0x0.".to_string());
    }

    let (palette, indices) = quantize_rgba(rgba_image.as_raw());
    #[cfg(not(target_arch = "wasm32"))]
    {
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
    #[cfg(target_arch = "wasm32")]
    {
        encode_indexed_png_pure_rust(out_width, out_height, &palette, &indices)
    }
}

fn optimize_avatar_png_sync(raw_bytes: Vec<u8>, max_dimension: u32) -> Result<Vec<u8>, String> {
    validate_max_dimension(max_dimension)?;
    let decoded = decode_avatar_image(&raw_bytes)?;
    encode_resized_indexed_png(&decoded, max_dimension)
}

/// Downscales an image preserving aspect ratio (with Lanczos3), quantizes it to
/// a <=256-color indexed palette, and optimizes the resulting PNG (`oxipng` on
/// native, pure-Rust `png` on WebAssembly).
///
/// Output is always a valid PNG so `storage.objects` `*_avatar.png` and
/// `*_avatar_thumb.png` RLS policies continue to apply cleanly.
pub async fn optimize_avatar_png(
    raw_bytes: Vec<u8>,
    max_dimension: u32,
) -> Result<Vec<u8>, String> {
    crate::api::run_cpu_task(move || optimize_avatar_png_sync(raw_bytes, max_dimension)).await?
}

fn optimize_avatar_png_pair_sync(
    raw_bytes: Vec<u8>,
    max_dimension: u32,
    thumb_dimension: u32,
) -> Result<AvatarAssetPair, String> {
    validate_pair_dimensions(max_dimension, thumb_dimension)?;
    let decoded = decode_avatar_image(&raw_bytes)?;
    let full_png = encode_resized_indexed_png(&decoded, max_dimension)?;
    let thumb_png = encode_resized_indexed_png(&decoded, thumb_dimension)?;
    Ok(AvatarAssetPair {
        full_png,
        thumb_png,
    })
}

/// Decodes an encoded avatar image once and emits both full and list-thumbnail
/// indexed PNG assets.
pub async fn optimize_avatar_png_pair(
    raw_bytes: Vec<u8>,
    max_dimension: u32,
    thumb_dimension: u32,
) -> Result<AvatarAssetPair, String> {
    crate::api::run_cpu_task(move || {
        optimize_avatar_png_pair_sync(raw_bytes, max_dimension, thumb_dimension)
    })
    .await?
}

fn optimize_avatar_rgba_sync(
    rgba_bytes: Vec<u8>,
    width: u32,
    height: u32,
    max_dimension: u32,
    thumb_dimension: u32,
) -> Result<AvatarAssetPair, String> {
    validate_pair_dimensions(max_dimension, thumb_dimension)?;
    if width == 0 || height == 0 {
        return Err("Avatar image dimensions must be greater than 0x0.".to_string());
    }
    if width > MAX_DECODE_WIDTH || height > MAX_DECODE_HEIGHT {
        return Err(format!(
            "Avatar image dimensions {width}x{height} exceed safe decode limit {MAX_DECODE_WIDTH}x{MAX_DECODE_HEIGHT}."
        ));
    }
    if rgba_bytes.is_empty() {
        return Err("Avatar RGBA bytes cannot be empty.".to_string());
    }
    let expected_len = (width as usize)
        .checked_mul(height as usize)
        .and_then(|pixels| pixels.checked_mul(4))
        .ok_or_else(|| "Avatar RGBA dimensions overflow buffer size.".to_string())?;
    if rgba_bytes.len() != expected_len {
        return Err(format!(
            "Avatar RGBA buffer length ({}) does not match expected {expected_len} bytes for {width}x{height}.",
            rgba_bytes.len()
        ));
    }

    let rgba = RgbaImage::from_raw(width, height, rgba_bytes)
        .ok_or_else(|| "Failed to construct RGBA image from raw buffer.".to_string())?;
    let image = DynamicImage::ImageRgba8(rgba);
    let full_png = encode_resized_indexed_png(&image, max_dimension)?;
    let thumb_png = encode_resized_indexed_png(&image, thumb_dimension)?;
    Ok(AvatarAssetPair {
        full_png,
        thumb_png,
    })
}

/// Optimizes a raw RGBA8888 avatar crop directly into full and list-thumbnail
/// indexed PNG assets without an intermediate PNG encode/decode round trip.
pub async fn optimize_avatar_rgba(
    rgba_bytes: Vec<u8>,
    width: u32,
    height: u32,
    max_dimension: u32,
    thumb_dimension: u32,
) -> Result<AvatarAssetPair, String> {
    crate::api::run_cpu_task(move || {
        optimize_avatar_rgba_sync(rgba_bytes, width, height, max_dimension, thumb_dimension)
    })
    .await?
}

#[cfg(test)]
mod tests {
    use super::{encode_indexed_png_pure_rust, quantize_rgba};
    use image::{Rgba, RgbaImage};

    #[test]
    fn pure_rust_indexed_png_encodes_opaque_and_omits_trns_chunk() {
        let mut img = RgbaImage::new(32, 32);
        for (x, y, pixel) in img.enumerate_pixels_mut() {
            *pixel = if (x + y) % 2 == 0 {
                Rgba([0x3a, 0x65, 0x5b, 0xff])
            } else {
                Rgba([0xf8, 0xfa, 0xf9, 0xff])
            };
        }

        let (palette, indices) = quantize_rgba(img.as_raw());
        let encoded =
            encode_indexed_png_pure_rust(32, 32, &palette, &indices).expect("opaque PNG encode");

        assert!(encoded.starts_with(b"\x89PNG\r\n\x1a\n"));
        assert!(
            !encoded.windows(4).any(|w| w == b"tRNS"),
            "fully opaque indexed PNG should omit tRNS chunk"
        );

        let decoded = image::load_from_memory(&encoded)
            .expect("decode pure-Rust opaque PNG")
            .to_rgba8();
        assert_eq!(decoded.dimensions(), (32, 32));
        assert_eq!(*decoded.get_pixel(0, 0), Rgba([0x3a, 0x65, 0x5b, 0xff]));
        assert_eq!(*decoded.get_pixel(1, 0), Rgba([0xf8, 0xfa, 0xf9, 0xff]));
    }

    #[test]
    fn pure_rust_indexed_png_preserves_transparent_and_semitransparent_trns_pixels() {
        let mut img = RgbaImage::new(32, 32);
        for (x, y, pixel) in img.enumerate_pixels_mut() {
            *pixel = match (x / 10, y / 10) {
                (0, 0) => Rgba([0x00, 0x00, 0x00, 0]),
                (1, 0) => Rgba([0x3a, 0x65, 0x5b, 128]),
                _ => Rgba([((x * 7) % 256) as u8, ((y * 11) % 256) as u8, 200, 255]),
            };
        }

        let (palette, indices) = quantize_rgba(img.as_raw());
        let encoded = encode_indexed_png_pure_rust(32, 32, &palette, &indices)
            .expect("transparent PNG encode");

        assert!(encoded.starts_with(b"\x89PNG\r\n\x1a\n"));
        assert!(
            encoded.windows(4).any(|w| w == b"tRNS"),
            "indexed PNG with alpha < 255 must include tRNS chunk"
        );

        let decoded = image::load_from_memory(&encoded)
            .expect("decode pure-Rust transparent PNG")
            .to_rgba8();
        assert_eq!(decoded.dimensions(), (32, 32));
        assert_eq!(decoded.get_pixel(2, 2)[3], 0);
        assert!(
            (i16::from(decoded.get_pixel(12, 2)[3]) - 128).abs() <= 16,
            "expected semi-transparent alpha near 128, got {}",
            decoded.get_pixel(12, 2)[3]
        );
        assert_eq!(decoded.get_pixel(28, 28)[3], 255);
    }

    #[test]
    fn pure_rust_indexed_png_quantized_gradient_with_alpha_round_trips() {
        let mut img = RgbaImage::new(64, 64);
        for (x, y, pixel) in img.enumerate_pixels_mut() {
            let alpha = if x < 16 {
                0
            } else if x < 32 {
                128
            } else {
                255
            };
            *pixel = Rgba([
                (x * 4) as u8,
                (y * 4) as u8,
                (((x + y) * 2) % 256) as u8,
                alpha,
            ]);
        }

        let (palette, indices) = quantize_rgba(img.as_raw());
        assert!(palette.len() <= 256);
        let encoded = encode_indexed_png_pure_rust(64, 64, &palette, &indices)
            .expect("neuquant transparent PNG encode");
        assert!(encoded.windows(4).any(|w| w == b"tRNS"));

        let decoded = image::load_from_memory(&encoded)
            .expect("decode neuquant pure-Rust PNG")
            .to_rgba8();
        assert_eq!(decoded.dimensions(), (64, 64));
        assert!(decoded.get_pixel(4, 4)[3] < 32);
        assert!(decoded.get_pixel(56, 56)[3] > 220);
    }
}
