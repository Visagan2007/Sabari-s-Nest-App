use std::io::Cursor;

use hostel_core::api::imaging::{optimize_avatar_png_pair, optimize_avatar_rgba, AvatarAssetPair};
use image::{ImageFormat, Rgba, RgbaImage};

const PNG_MAGIC: &[u8; 8] = b"\x89PNG\r\n\x1a\n";

fn encode_rgba_png(image: &RgbaImage) -> Vec<u8> {
    let mut out = Vec::new();
    image
        .write_to(&mut Cursor::new(&mut out), ImageFormat::Png)
        .expect("encode synthetic PNG");
    out
}

fn synthetic_noisy_avatar_png(width: u32, height: u32) -> (Vec<u8>, usize) {
    let mut state: u32 = 0x1234_5678;
    let mut img = RgbaImage::new(width, height);
    for (x, y, pixel) in img.enumerate_pixels_mut() {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        let grain = ((state >> 24) & 0x1f) as i32 - 16;
        let base_r = ((x * 255) / width) as i32;
        let base_g = ((y * 255) / height) as i32;
        let dx = x as f32 - width as f32 * 0.5;
        let dy = y as f32 - height as f32 * 0.5;
        let dist = (dx * dx + dy * dy).sqrt();
        let base_b = (128.0 + 100.0 * (dist * 0.03).sin()) as i32;
        let r = (base_r + grain).clamp(0, 255) as u8;
        let g = (base_g + grain).clamp(0, 255) as u8;
        let b = (base_b + grain).clamp(0, 255) as u8;
        *pixel = Rgba([r, g, b, 255]);
    }
    let raw_len = img.as_raw().len();
    (encode_rgba_png(&img), raw_len)
}

fn crc32_chunk(chunk_type: &[u8; 4], data: &[u8]) -> Vec<u8> {
    let mut crc: u32 = 0xffff_ffff;
    for &byte in chunk_type.iter().chain(data.iter()) {
        crc ^= u32::from(byte);
        for _ in 0..8 {
            let mask = if (crc & 1) != 0 { 0xedb8_8320 } else { 0 };
            crc = (crc >> 1) ^ mask;
        }
    }
    crc ^= 0xffff_ffff;

    let mut out = Vec::with_capacity(12 + data.len());
    out.extend_from_slice(&(data.len() as u32).to_be_bytes());
    out.extend_from_slice(chunk_type);
    out.extend_from_slice(data);
    out.extend_from_slice(&crc.to_be_bytes());
    out
}

fn forged_png_with_dimensions(width: u32, height: u32) -> Vec<u8> {
    let mut bytes = Vec::from(*PNG_MAGIC);
    let mut ihdr = Vec::with_capacity(13);
    ihdr.extend_from_slice(&width.to_be_bytes());
    ihdr.extend_from_slice(&height.to_be_bytes());
    ihdr.extend_from_slice(&[8, 6, 0, 0, 0]);
    bytes.extend_from_slice(&crc32_chunk(b"IHDR", &ihdr));
    bytes.extend_from_slice(&crc32_chunk(
        b"IDAT",
        &[0x78, 0x9c, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01],
    ));
    bytes.extend_from_slice(&crc32_chunk(b"IEND", &[]));
    bytes
}

#[tokio::test]
async fn optimize_avatar_png_downscales_and_compresses_noisy_rgba_png() {
    let (raw_png, raw_rgba_len) = synthetic_noisy_avatar_png(1080, 1080);
    assert!(
        raw_png.len() > 500_000,
        "synthetic PNG must exceed 500 KB, got {} bytes",
        raw_png.len()
    );

    let pair = optimize_avatar_png_pair(raw_png, 512, 128)
        .await
        .expect("optimization should succeed");
    let optimized = pair.full_png;
    assert!(optimized.starts_with(PNG_MAGIC));
    assert!(pair.thumb_png.starts_with(PNG_MAGIC));

    let decoded = image::load_from_memory(&optimized).expect("optimized output must decode");
    assert!(decoded.width() <= 512);
    assert!(decoded.height() <= 512);
    assert!(
        optimized.len() < 250_000,
        "optimized PNG must be < 250 KB, got {} bytes",
        optimized.len()
    );
    assert!(
        pair.thumb_png.len() < optimized.len(),
        "thumb ({} bytes) must be smaller than full ({} bytes)",
        pair.thumb_png.len(),
        optimized.len()
    );
    assert!(
        optimized.len() * 2 < raw_rgba_len,
        "optimized PNG ({}) must be > 50% smaller than raw RGBA ({})",
        optimized.len(),
        raw_rgba_len
    );
}

#[tokio::test]
async fn optimize_avatar_png_preserves_aspect_ratio_and_alpha() {
    let mut img = RgbaImage::new(1200, 600);
    for (x, y, pixel) in img.enumerate_pixels_mut() {
        let alpha = if x < 120 || y < 120 { 0 } else { 255 };
        *pixel = Rgba([(x % 256) as u8, (y % 256) as u8, 120, alpha]);
    }
    let raw_png = encode_rgba_png(&img);

    let pair = optimize_avatar_png_pair(raw_png, 512, 128)
        .await
        .expect("alpha PNG should optimize");
    let decoded = image::load_from_memory(&pair.full_png)
        .expect("optimized alpha PNG must decode")
        .to_rgba8();
    assert_eq!(decoded.width(), 512);
    assert_eq!(decoded.height(), 256);
    assert_eq!(decoded.get_pixel(0, 0)[3], 0);
    assert_eq!(decoded.get_pixel(400, 200)[3], 255);
}

#[tokio::test]
async fn optimize_avatar_png_handles_small_solid_image() {
    let img = RgbaImage::from_pixel(16, 16, Rgba([0x3a, 0x65, 0x5b, 0xff]));
    let raw_png = encode_rgba_png(&img);

    let pair = optimize_avatar_png_pair(raw_png, 512, 128)
        .await
        .expect("small solid PNG should optimize");
    assert!(pair.full_png.starts_with(PNG_MAGIC));
    let decoded = image::load_from_memory(&pair.full_png)
        .expect("small optimized PNG must decode")
        .to_rgba8();
    assert_eq!((decoded.width(), decoded.height()), (16, 16));
    assert_eq!(*decoded.get_pixel(0, 0), Rgba([0x3a, 0x65, 0x5b, 0xff]));
}

#[tokio::test]
async fn optimize_avatar_png_rejects_corrupt_empty_zero_and_invalid_inputs() {
    assert!(optimize_avatar_png_pair(vec![1, 2, 3], 512, 128)
        .await
        .is_err());
    assert!(optimize_avatar_png_pair(Vec::new(), 512, 128)
        .await
        .is_err());

    let valid_small = encode_rgba_png(&RgbaImage::from_pixel(8, 8, Rgba([10, 20, 30, 255])));
    assert!(optimize_avatar_png_pair(valid_small.clone(), 0, 32)
        .await
        .is_err());
    assert!(optimize_avatar_png_pair(valid_small.clone(), 63, 32)
        .await
        .is_err());
    assert!(optimize_avatar_png_pair(valid_small.clone(), 1025, 128)
        .await
        .is_err());
    assert!(optimize_avatar_png_pair(valid_small.clone(), 512, 31)
        .await
        .is_err());
    assert!(optimize_avatar_png_pair(valid_small, 256, 257)
        .await
        .is_err());

    assert!(
        optimize_avatar_png_pair(forged_png_with_dimensions(0, 0), 512, 128)
            .await
            .is_err()
    );
    let bomb_err = optimize_avatar_png_pair(forged_png_with_dimensions(8_000, 8_000), 512, 128)
        .await
        .err()
        .expect("8000x8000 bomb must be rejected by dimension limit");
    assert!(
        bomb_err.contains("limit"),
        "expected dimension/decode limit error, got: {bomb_err}"
    );
    assert!(
        optimize_avatar_png_pair(forged_png_with_dimensions(50_000, 50_000), 512, 128)
            .await
            .is_err()
    );
    let size_err = optimize_avatar_png_pair(vec![0u8; 16 * 1024 * 1024 + 1], 512, 128)
        .await
        .err()
        .expect("oversized raw input must be rejected before decoding");
    assert!(
        size_err.contains("exceeds maximum"),
        "expected input size limit error, got: {size_err}"
    );
}

#[tokio::test]
async fn optimize_avatar_png_rejects_truncated_png_mid_idat() {
    let (full_png, _) = synthetic_noisy_avatar_png(128, 128);
    assert!(full_png.len() > 100);
    let truncated = full_png[..full_png.len() / 2].to_vec();
    // Sanity check: header is still readable so this exercises decode() failure.
    let reader = image::ImageReader::new(Cursor::new(&truncated))
        .with_guessed_format()
        .expect("format should still guess PNG");
    assert_eq!(reader.into_dimensions().expect("IHDR intact"), (128, 128));

    assert!(optimize_avatar_png_pair(truncated, 512, 128).await.is_err());
}

#[tokio::test]
async fn optimize_avatar_png_accepts_4k_png_and_preserves_aspect_ratio() {
    let mut img = RgbaImage::new(3840, 2160);
    for (x, y, pixel) in img.enumerate_pixels_mut() {
        let r = ((x * 255) / 3840) as u8;
        let g = ((y * 255) / 2160) as u8;
        *pixel = Rgba([r, g, 128, 255]);
    }
    let raw_png = encode_rgba_png(&img);

    let pair = optimize_avatar_png_pair(raw_png, 512, 128)
        .await
        .expect("4K PNG should optimize");
    assert!(pair.full_png.starts_with(PNG_MAGIC));
    let decoded = image::load_from_memory(&pair.full_png).expect("optimized 4K PNG must decode");
    assert_eq!((decoded.width(), decoded.height()), (512, 288));
    let thumb = image::load_from_memory(&pair.thumb_png).expect("optimized 4K thumb must decode");
    assert_eq!((thumb.width(), thumb.height()), (128, 72));
}

#[tokio::test]
async fn optimize_avatar_png_decodes_jpeg_and_webp_inputs() {
    let mut img = RgbaImage::new(640, 480);
    for (x, y, pixel) in img.enumerate_pixels_mut() {
        *pixel = Rgba([(x % 256) as u8, (y % 256) as u8, 180, 255]);
    }

    let mut jpeg_bytes = Vec::new();
    image::DynamicImage::ImageRgba8(img.clone())
        .to_rgb8()
        .write_to(&mut Cursor::new(&mut jpeg_bytes), ImageFormat::Jpeg)
        .expect("encode synthetic JPEG");
    let from_jpeg = optimize_avatar_png_pair(jpeg_bytes, 512, 128)
        .await
        .expect("JPEG should optimize to PNG");
    assert!(from_jpeg.full_png.starts_with(PNG_MAGIC));
    let decoded_jpeg =
        image::load_from_memory(&from_jpeg.full_png).expect("JPEG output must decode");
    assert_eq!((decoded_jpeg.width(), decoded_jpeg.height()), (512, 384));

    let mut webp_bytes = Vec::new();
    img.write_to(&mut Cursor::new(&mut webp_bytes), ImageFormat::WebP)
        .expect("encode synthetic WebP");
    let from_webp = optimize_avatar_png_pair(webp_bytes, 512, 128)
        .await
        .expect("WebP should optimize to PNG");
    assert!(from_webp.full_png.starts_with(PNG_MAGIC));
    let decoded_webp =
        image::load_from_memory(&from_webp.full_png).expect("WebP output must decode");
    assert_eq!((decoded_webp.width(), decoded_webp.height()), (512, 384));
}

fn synthetic_noisy_rgba_image(width: u32, height: u32) -> RgbaImage {
    let mut state: u32 = 0x1234_5678;
    let mut img = RgbaImage::new(width, height);
    for (x, y, pixel) in img.enumerate_pixels_mut() {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        let grain = ((state >> 24) & 0x1f) as i32 - 16;
        let base_r = ((x * 255) / width) as i32;
        let base_g = ((y * 255) / height) as i32;
        let dx = x as f32 - width as f32 * 0.5;
        let dy = y as f32 - height as f32 * 0.5;
        let dist = (dx * dx + dy * dy).sqrt();
        let base_b = (128.0 + 100.0 * (dist * 0.03).sin()) as i32;
        let r = (base_r + grain).clamp(0, 255) as u8;
        let g = (base_g + grain).clamp(0, 255) as u8;
        let b = (base_b + grain).clamp(0, 255) as u8;
        *pixel = Rgba([r, g, b, 255]);
    }
    img
}

#[tokio::test]
async fn optimizes_1080p_raw_rgba_into_full_and_thumb_pngs() {
    let rgba_img = synthetic_noisy_rgba_image(1080, 1080);
    let raw_rgba = rgba_img.into_raw();

    let pair: AvatarAssetPair = optimize_avatar_rgba(raw_rgba, 1080, 1080, 512, 128)
        .await
        .expect("raw RGBA pair must succeed");
    assert!(pair.full_png.starts_with(PNG_MAGIC));
    assert!(pair.thumb_png.starts_with(PNG_MAGIC));

    let full = image::load_from_memory(&pair.full_png).expect("full PNG must decode");
    let thumb = image::load_from_memory(&pair.thumb_png).expect("thumb PNG must decode");
    assert!(full.width() <= 512 && full.height() <= 512);
    assert!(thumb.width() <= 128 && thumb.height() <= 128);
    assert!(
        pair.thumb_png.len() < pair.full_png.len(),
        "thumb ({} bytes) must be smaller than full ({} bytes)",
        pair.thumb_png.len(),
        pair.full_png.len()
    );
}

#[tokio::test]
async fn optimizes_encoded_png_into_full_and_thumb_pair() {
    let (raw_png, _) = synthetic_noisy_avatar_png(1080, 1080);
    let pair: AvatarAssetPair = optimize_avatar_png_pair(raw_png, 512, 128)
        .await
        .expect("encoded PNG pair must succeed");
    assert!(pair.full_png.starts_with(PNG_MAGIC));
    assert!(pair.thumb_png.starts_with(PNG_MAGIC));

    let full = image::load_from_memory(&pair.full_png).expect("full PNG must decode");
    let thumb = image::load_from_memory(&pair.thumb_png).expect("thumb PNG must decode");
    assert!(full.width() <= 512 && full.height() <= 512);
    assert!(thumb.width() <= 128 && thumb.height() <= 128);
    assert!(pair.thumb_png.len() < pair.full_png.len());
}

#[tokio::test]
async fn rejects_mismatched_and_zero_dimension_rgba_buffers() {
    assert!(optimize_avatar_rgba(Vec::new(), 100, 100, 512, 128)
        .await
        .is_err());
    assert!(optimize_avatar_rgba(Vec::new(), 0, 100, 512, 128)
        .await
        .is_err());
    assert!(optimize_avatar_rgba(vec![0u8; 400], 100, 0, 512, 128)
        .await
        .is_err());
    assert!(optimize_avatar_rgba(vec![0u8; 4097 * 4], 4097, 1, 512, 128)
        .await
        .is_err());
    assert!(optimize_avatar_rgba(vec![0u8; 4097 * 4], 1, 4097, 512, 128)
        .await
        .is_err());
    assert!(
        optimize_avatar_rgba(vec![0u8; 16 * 16 * 4 - 1], 16, 16, 512, 128)
            .await
            .is_err()
    );
    assert!(
        optimize_avatar_rgba(vec![0u8; 16 * 16 * 4], 16, 16, 512, 31)
            .await
            .is_err()
    );
    assert!(
        optimize_avatar_rgba(vec![0u8; 16 * 16 * 4], 16, 16, 256, 257)
            .await
            .is_err()
    );
}

#[tokio::test]
async fn preserves_straight_alpha_in_raw_rgba_pair() {
    let img = RgbaImage::from_pixel(64, 64, Rgba([200, 100, 50, 128]));
    let pair = optimize_avatar_rgba(img.into_raw(), 64, 64, 512, 128)
        .await
        .expect("semi-transparent straight RGBA pair must succeed");

    for png in [pair.full_png, pair.thumb_png] {
        let decoded = image::load_from_memory(&png)
            .expect("output PNG must decode")
            .to_rgba8();
        assert_eq!(*decoded.get_pixel(32, 32), Rgba([200, 100, 50, 128]));
    }
}
