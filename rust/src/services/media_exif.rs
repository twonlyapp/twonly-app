/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! Writes EXIF metadata into a WebP file.
//!
//! A WebP that carries metadata has to use the extended layout: a `VP8X` chunk
//! declares which optional chunks follow, and the metadata lives in its own
//! `EXIF` chunk. Neither the `image` crate nor libwebp will write that, so the
//! RIFF container is assembled here.
//!
//! Only the fields the gallery needs exist today. `ExifMetadata` is the place
//! to add more: give it a field, then a matching entry in `tiff_block`.

use crate::error::{Result, TwonlyError};
use chrono::{DateTime, Utc};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::Path;
use std::str::FromStr;

/// EXIF stores timestamps as local wall-clock text with no zone.
const DATE_FORMAT: &str = "%Y:%m:%d %H:%M:%S";

const TAG_DATE_TIME: u16 = 0x0132;

const TAG_EXIF_IFD: u16 = 0x8769;

const TAG_GPS_IFD: u16 = 0x8825;

const TAG_DATE_TIME_ORIGINAL: u16 = 0x9003;

const TAG_DATE_TIME_DIGITIZED: u16 = 0x9004;

/// The zone of DateTimeOriginal. Times here are UTC, so always "+00:00".
const TAG_OFFSET_TIME_ORIGINAL: u16 = 0x9011;

const TAG_GPS_VERSION: u16 = 0x0000;

const TAG_GPS_LATITUDE_REF: u16 = 0x0001;

const TAG_GPS_LATITUDE: u16 = 0x0002;

const TAG_GPS_LONGITUDE_REF: u16 = 0x0003;

const TAG_GPS_LONGITUDE: u16 = 0x0004;

const TAG_GPS_HORIZONTAL_ERROR: u16 = 0x001f;

const TYPE_BYTE: u16 = 1;

const TYPE_ASCII: u16 = 2;

const TYPE_LONG: u16 = 4;

const TYPE_RATIONAL: u16 = 5;

/// The `VP8X` flag bit that says an `EXIF` chunk is present.
const FLAG_EXIF: u8 = 0b0000_1000;

/// The `VP8X` flag bit that says the image has transparency.
const FLAG_ALPHA: u8 = 0b0001_0000;

#[derive(Default, Debug)]

pub struct ExifMetadata {
    pub created_at: Option<DateTime<Utc>>,
    pub latitude: Option<f64>,
    pub longitude: Option<f64>,
    pub accuracy: Option<f64>,
}

impl ExifMetadata {
    fn is_empty(&self) -> bool {
        self.created_at.is_none() && (self.latitude.is_none() || self.longitude.is_none())
    }
}

/// Removes the complete EXIF block from the WebP upload copy without decoding
/// or recompressing its pixels.
pub(crate) fn remove_exif_from_file(path: &std::path::Path) -> Result<()> {
    let bytes = std::fs::read(path)?;

    let stripped = without_exif(&bytes)?;

    if stripped != bytes {
        std::fs::write(path, stripped)?;
    }

    Ok(())
}

fn without_exif(webp: &[u8]) -> Result<Vec<u8>> {
    let chunks = parse_chunks(webp)?;

    if !chunks.iter().any(|chunk| chunk.id == *b"EXIF") {
        return Ok(webp.to_vec());
    }

    let mut body = Vec::new();

    for chunk in chunks {
        if chunk.id == *b"EXIF" {
            continue;
        }

        if chunk.id == *b"VP8X" {
            let mut header = chunk.payload.to_vec();

            if let Some(flags) = header.first_mut() {
                *flags &= !FLAG_EXIF;
            }

            write_chunk(&mut body, &chunk.id, &header);
        } else {
            write_chunk(&mut body, &chunk.id, chunk.payload);
        }
    }

    let mut output = Vec::with_capacity(body.len() + 12);

    output.extend_from_slice(b"RIFF");

    output.extend_from_slice(&((body.len() + 4) as u32).to_le_bytes());

    output.extend_from_slice(b"WEBP");

    output.extend_from_slice(&body);

    Ok(output)
}

/// Returns the WebP bytes with an `EXIF` chunk attached, converting a simple
/// file to the extended layout when needed.
#[cfg(test)]
fn with_exif(webp: &[u8], metadata: &ExifMetadata) -> Result<Vec<u8>> {
    if metadata.is_empty() {
        return Ok(webp.to_vec());
    }

    let chunks = parse_chunks(webp)?;

    let (width, height) = dimensions(&chunks)?;

    let has_alpha = chunks.iter().any(has_alpha_channel);

    let mut body = Vec::new();

    let mut flags = chunks
        .iter()
        .find(|chunk| chunk.id == *b"VP8X")
        .and_then(|chunk| chunk.payload.first().copied())
        .unwrap_or(0)
        | FLAG_EXIF;

    if has_alpha {
        flags |= FLAG_ALPHA;
    }

    // VP8X carries the canvas size as width-1/height-1 in 24 bits each.
    let mut vp8x = Vec::with_capacity(10);

    vp8x.push(flags);

    vp8x.extend_from_slice(&[0, 0, 0]);

    vp8x.extend_from_slice(&(width - 1).to_le_bytes()[0..3]);

    vp8x.extend_from_slice(&(height - 1).to_le_bytes()[0..3]);

    write_chunk(&mut body, b"VP8X", &vp8x);

    for chunk in &chunks {
        // A stale header or metadata block from the source is replaced.
        if chunk.id == *b"VP8X" || chunk.id == *b"EXIF" {
            continue;
        }

        write_chunk(&mut body, &chunk.id, chunk.payload);
    }

    write_chunk(&mut body, b"EXIF", &tiff_block(metadata));

    let mut output = Vec::with_capacity(body.len() + 12);

    output.extend_from_slice(b"RIFF");

    output.extend_from_slice(&((body.len() + 4) as u32).to_le_bytes());

    output.extend_from_slice(b"WEBP");

    output.extend_from_slice(&body);

    Ok(output)
}

/// Stamps a gallery export by streaming the existing compressed chunks. A
/// full-resolution Memory is neither decoded nor held in two byte buffers.
pub(crate) fn write_with_exif(
    source: &Path, destination: &Path, metadata: &ExifMetadata,
) -> Result<()> {
    if metadata.is_empty() {
        std::fs::copy(source, destination)?;

        return Ok(());
    }

    let mut input = std::io::BufReader::with_capacity(256 * 1024, std::fs::File::open(source)?);

    let length = input.get_ref().metadata()?.len();

    let mut riff = [0_u8; 12];

    input.read_exact(&mut riff)?;

    if &riff[..4] != b"RIFF" || &riff[8..] != b"WEBP" {
        return Err(TwonlyError::Generic("not a WebP file".into()));
    }

    let mut chunks = Vec::new();

    let mut image_headers = Vec::new();

    let mut offset = 12_u64;

    while offset + 8 <= length {
        input.seek(SeekFrom::Start(offset))?;

        let mut header = [0_u8; 8];

        input.read_exact(&mut header)?;

        let id: [u8; 4] = header[..4].try_into().unwrap();

        let size = u32::from_le_bytes(header[4..].try_into().unwrap());

        let end = offset + 8 + u64::from(size) + u64::from(size & 1);

        if end > length {
            return Err(TwonlyError::Generic(
                "WebP chunk runs past the end of the file".into(),
            ));
        }

        if matches!(&id, b"VP8X" | b"VP8 " | b"VP8L" | b"ALPH") {
            let mut payload = vec![0; (size as usize).min(10)];

            input.read_exact(&mut payload)?;

            image_headers.push((id, payload));
        }

        chunks.push((id, offset, size));

        offset = end;
    }

    let headers: Vec<_> = image_headers
        .iter()
        .map(|(id, payload)| Chunk { id: *id, payload })
        .collect();

    let (width, height) = dimensions(&headers)?;

    let mut flags = headers
        .iter()
        .find(|chunk| chunk.id == *b"VP8X")
        .and_then(|chunk| chunk.payload.first().copied())
        .unwrap_or(0)
        | FLAG_EXIF;

    if headers.iter().any(has_alpha_channel) {
        flags |= FLAG_ALPHA;
    }

    let mut vp8x = vec![flags, 0, 0, 0];

    vp8x.extend_from_slice(&(width - 1).to_le_bytes()[..3]);

    vp8x.extend_from_slice(&(height - 1).to_le_bytes()[..3]);

    let exif = tiff_block(metadata);

    let retained = chunks
        .iter()
        .filter(|(id, _, _)| !matches!(id, b"VP8X" | b"EXIF"));

    let body_size = 18
        + retained
            .clone()
            .map(|(_, _, size)| 8 + u64::from(*size) + u64::from(size & 1))
            .sum::<u64>()
        + 8
        + exif.len() as u64
        + (exif.len() & 1) as u64;

    let riff_size = u32::try_from(body_size + 4)
        .map_err(|_| TwonlyError::Generic("WebP export exceeds the RIFF size limit".into()))?;

    let mut output =
        std::io::BufWriter::with_capacity(256 * 1024, std::fs::File::create(destination)?);

    output.write_all(b"RIFF")?;

    output.write_all(&riff_size.to_le_bytes())?;

    output.write_all(b"WEBP")?;

    let mut prefix = Vec::new();

    write_chunk(&mut prefix, b"VP8X", &vp8x);

    output.write_all(&prefix)?;

    for (_, start, size) in retained {
        input.seek(SeekFrom::Start(*start))?;

        std::io::copy(
            &mut (&mut input).take(8 + u64::from(*size) + u64::from(size & 1)),
            &mut output,
        )?;
    }

    let mut suffix = Vec::new();

    write_chunk(&mut suffix, b"EXIF", &exif);

    output.write_all(&suffix)?;

    output.flush()?;

    Ok(())
}

struct Chunk<'a> {
    id: [u8; 4],
    payload: &'a [u8],
}

fn parse_chunks(webp: &[u8]) -> Result<Vec<Chunk<'_>>> {
    if webp.len() < 12 || &webp[0..4] != b"RIFF" || &webp[8..12] != b"WEBP" {
        return Err(TwonlyError::Generic("not a WebP file".into()));
    }

    let mut chunks = Vec::new();

    let mut offset = 12;

    while offset + 8 <= webp.len() {
        let mut id = [0_u8; 4];

        id.copy_from_slice(&webp[offset..offset + 4]);

        let size = u32::from_le_bytes(webp[offset + 4..offset + 8].try_into().unwrap()) as usize;

        let start = offset + 8;

        let end = start
            .checked_add(size)
            .filter(|end| *end <= webp.len())
            .ok_or_else(|| {
                TwonlyError::Generic("WebP chunk runs past the end of the file".into())
            })?;

        chunks.push(Chunk {
            id,
            payload: &webp[start..end],
        });

        // Chunks are padded to an even length.
        offset = end + (size & 1);
    }

    Ok(chunks)
}

/// Lossy WebP keeps transparency in a separate `ALPH` chunk, while lossless
/// declares it with a flag inside its own header.
fn has_alpha_channel(chunk: &Chunk<'_>) -> bool {
    if chunk.id == *b"ALPH" {
        return true;
    }

    if chunk.id == *b"VP8L" && chunk.payload.len() >= 5 {
        let bits = u32::from_le_bytes(chunk.payload[1..5].try_into().unwrap());

        // width(14) height(14) alpha(1) version(3)
        return (bits >> 28) & 1 == 1;
    }

    false
}

/// Canvas size, read from whichever bitstream chunk this file uses.
fn dimensions(chunks: &[Chunk<'_>]) -> Result<(u32, u32)> {
    for chunk in chunks {
        match &chunk.id {
            b"VP8X" if chunk.payload.len() >= 10 => {
                let width =
                    u32::from_le_bytes([chunk.payload[4], chunk.payload[5], chunk.payload[6], 0])
                        + 1;

                let height =
                    u32::from_le_bytes([chunk.payload[7], chunk.payload[8], chunk.payload[9], 0])
                        + 1;

                return Ok((width, height));
            }
            // Lossy: the dimensions sit after the 3-byte start code and sync.
            b"VP8 " if chunk.payload.len() >= 10 => {
                let width = u16::from_le_bytes([chunk.payload[6], chunk.payload[7]]) & 0x3FFF;

                let height = u16::from_le_bytes([chunk.payload[8], chunk.payload[9]]) & 0x3FFF;

                return Ok((u32::from(width), u32::from(height)));
            }
            // Lossless: 14-bit width and height packed after the signature byte.
            b"VP8L" if chunk.payload.len() >= 5 => {
                let bits = u32::from_le_bytes(chunk.payload[1..5].try_into().unwrap());

                return Ok(((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1));
            }
            _ => {}
        }
    }

    Err(TwonlyError::Generic(
        "WebP file has no bitstream chunk".into(),
    ))
}

fn write_chunk(output: &mut Vec<u8>, id: &[u8; 4], payload: &[u8]) {
    output.extend_from_slice(id);

    output.extend_from_slice(&(payload.len() as u32).to_le_bytes());

    output.extend_from_slice(payload);

    if payload.len() % 2 == 1 {
        output.push(0);
    }
}

/// Builds a little-endian TIFF header with Exif and GPS sub-IFDs.
fn tiff_block(metadata: &ExifMetadata) -> Vec<u8> {
    let mut ifd0: Vec<(u16, u16, Vec<u8>)> = Vec::new();

    let mut exif: Vec<(u16, u16, Vec<u8>)> = Vec::new();

    let mut gps: Vec<(u16, u16, Vec<u8>)> = Vec::new();

    if let Some(created_at) = metadata.created_at {
        let text = format!("{}\0", created_at.format(DATE_FORMAT)).into_bytes();

        ifd0.push((TAG_DATE_TIME, TYPE_ASCII, text.clone()));

        exif.push((TAG_DATE_TIME_ORIGINAL, TYPE_ASCII, text.clone()));

        exif.push((TAG_DATE_TIME_DIGITIZED, TYPE_ASCII, text));

        exif.push((TAG_OFFSET_TIME_ORIGINAL, TYPE_ASCII, b"+00:00\0".to_vec()));
    }

    if let (Some(latitude), Some(longitude)) = (metadata.latitude, metadata.longitude) {
        gps.push((TAG_GPS_VERSION, TYPE_BYTE, vec![2, 3, 0, 0]));

        gps.push((
            TAG_GPS_LATITUDE_REF,
            TYPE_ASCII,
            vec![if latitude < 0.0 { b'S' } else { b'N' }, 0],
        ));

        gps.push((TAG_GPS_LATITUDE, TYPE_RATIONAL, coordinate(latitude)));

        gps.push((
            TAG_GPS_LONGITUDE_REF,
            TYPE_ASCII,
            vec![if longitude < 0.0 { b'W' } else { b'E' }, 0],
        ));

        gps.push((TAG_GPS_LONGITUDE, TYPE_RATIONAL, coordinate(longitude)));

        if let Some(accuracy) = metadata
            .accuracy
            .filter(|value| value.is_finite() && *value >= 0.0)
        {
            gps.push((TAG_GPS_HORIZONTAL_ERROR, TYPE_RATIONAL, rational(accuracy)));
        }
    }

    let mut output = Vec::new();

    output.extend_from_slice(b"II\x2a\x00");

    output.extend_from_slice(&8_u32.to_le_bytes());

    let pointer_count = usize::from(!exif.is_empty()) + usize::from(!gps.is_empty());

    let ifd0_size = ifd_size(&ifd0, pointer_count);

    let exif_ifd_offset = 8 + ifd0_size;

    let gps_ifd_offset = exif_ifd_offset + ifd_size(&exif, 0);

    if !exif.is_empty() {
        ifd0.push((
            TAG_EXIF_IFD,
            TYPE_LONG,
            (exif_ifd_offset as u32).to_le_bytes().to_vec(),
        ));
    }

    if !gps.is_empty() {
        ifd0.push((
            TAG_GPS_IFD,
            TYPE_LONG,
            (gps_ifd_offset as u32).to_le_bytes().to_vec(),
        ));
    }

    output.extend_from_slice(&serialize_ifd(&ifd0, 8));

    output.extend_from_slice(&serialize_ifd(&exif, exif_ifd_offset));

    output.extend_from_slice(&serialize_ifd(&gps, gps_ifd_offset));

    output
}

/// Reads what `tiff_block` writes (and what the memories importer page
/// writes): the original date with its zone, and the GPS position. Used when
/// an imported memory has no encrypted metadata. Bounded: unknown tags are
/// skipped and every offset is checked against the block.
pub fn read_exif(webp: &[u8]) -> Result<ExifMetadata> {
    let chunks = parse_chunks(webp)?;

    let Some(chunk) = chunks.iter().find(|chunk| chunk.id == *b"EXIF") else {
        return Ok(ExifMetadata::default());
    };

    let tiff = chunk.payload;

    let invalid = || TwonlyError::Generic("invalid EXIF block".into());

    let u16_at = |at: usize| -> Result<u16> {
        tiff.get(at..at + 2)
            .map(|b| u16::from_le_bytes([b[0], b[1]]))
            .ok_or_else(invalid)
    };

    let u32_at = |at: usize| -> Result<u32> {
        tiff.get(at..at + 4)
            .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
            .ok_or_else(invalid)
    };

    if tiff.get(0..4) != Some(b"II\x2a\x00".as_slice()) {
        return Err(invalid());
    }

    // tag -> (type, count, value bytes)
    let read_ifd = |offset: usize| -> Result<Vec<(u16, u16, Vec<u8>)>> {
        let count = usize::from(u16_at(offset)?);

        if count > 64 {
            return Err(invalid());
        }

        let mut entries = Vec::with_capacity(count);

        for index in 0..count {
            let at = offset + 2 + index * 12;

            let tag = u16_at(at)?;

            let kind = u16_at(at + 2)?;

            let n = u32_at(at + 4)? as usize;

            let size = match kind {
                TYPE_RATIONAL => n.checked_mul(8),
                TYPE_LONG => n.checked_mul(4),
                _ => Some(n),
            }
            .filter(|size| *size <= 1024)
            .ok_or_else(invalid)?;

            let start = if size <= 4 {
                at + 8
            } else {
                u32_at(at + 8)? as usize
            };

            let data = tiff.get(start..start + size).ok_or_else(invalid)?.to_vec();

            entries.push((tag, kind, data));
        }

        Ok(entries)
    };

    let find = |entries: &[(u16, u16, Vec<u8>)], tag: u16| -> Option<Vec<u8>> {
        entries
            .iter()
            .find(|(t, _, _)| *t == tag)
            .map(|(_, _, data)| data.clone())
    };

    let pointer = |data: Option<Vec<u8>>| -> Option<usize> {
        data.filter(|d| d.len() == 4)
            .map(|d| u32::from_le_bytes([d[0], d[1], d[2], d[3]]) as usize)
    };

    let text = |data: Option<Vec<u8>>| -> Option<String> {
        data.map(|d| {
            String::from_utf8_lossy(&d)
                .trim_end_matches('\0')
                .to_string()
        })
    };

    let ifd0 = read_ifd(u32_at(4)? as usize)?;

    let exif = match pointer(find(&ifd0, TAG_EXIF_IFD)) {
        Some(offset) => read_ifd(offset)?,
        None => Vec::new(),
    };

    let gps = match pointer(find(&ifd0, TAG_GPS_IFD)) {
        Some(offset) => read_ifd(offset)?,
        None => Vec::new(),
    };

    let date =
        text(find(&exif, TAG_DATE_TIME_ORIGINAL)).or_else(|| text(find(&ifd0, TAG_DATE_TIME)));

    let offset = text(find(&exif, TAG_OFFSET_TIME_ORIGINAL));

    let created_at = date.and_then(|date| {
        let naive = chrono::NaiveDateTime::parse_from_str(&date, DATE_FORMAT).ok()?;

        // Without a zone the wall-clock time is taken as UTC, as written.
        let zone = offset
            .as_deref()
            .and_then(|offset| chrono::FixedOffset::from_str(offset).ok())
            .unwrap_or_else(|| chrono::FixedOffset::east_opt(0).expect("zero offset"));

        naive
            .and_local_timezone(zone)
            .single()
            .map(|time| time.with_timezone(&Utc))
    });

    let rationals = |data: Option<Vec<u8>>| -> Option<f64> {
        let data = data.filter(|d| d.len() == 24)?;

        let part = |i: usize| {
            let n = u32::from_le_bytes(data[i * 8..i * 8 + 4].try_into().expect("4 bytes"));

            let d = u32::from_le_bytes(data[i * 8 + 4..i * 8 + 8].try_into().expect("4 bytes"));

            if d == 0 {
                None
            } else {
                Some(f64::from(n) / f64::from(d))
            }
        };

        Some(part(0)? + part(1)? / 60.0 + part(2)? / 3600.0)
    };

    let sign = |reference: Option<Vec<u8>>, negative: u8| {
        if reference.and_then(|r| r.first().copied()) == Some(negative) {
            -1.0
        } else {
            1.0
        }
    };

    let latitude = rationals(find(&gps, TAG_GPS_LATITUDE))
        .map(|v| v * sign(find(&gps, TAG_GPS_LATITUDE_REF), b'S'));

    let longitude = rationals(find(&gps, TAG_GPS_LONGITUDE))
        .map(|v| v * sign(find(&gps, TAG_GPS_LONGITUDE_REF), b'W'));

    let (latitude, longitude) = match (latitude, longitude) {
        (Some(lat), Some(lon)) if lat.abs() <= 90.0 && lon.abs() <= 180.0 => (Some(lat), Some(lon)),
        _ => (None, None),
    };

    Ok(ExifMetadata {
        created_at,
        latitude,
        longitude,
        accuracy: None,
    })
}

/// The capture dates a photo's EXIF data states (DateTime, DateTimeOriginal
/// and DateTimeDigitized), as the "YYYY:MM:DD HH:MM:SS" wall-clock text EXIF
/// stores. Reads JPEG, HEIF, PNG, WebP and TIFF files. A file without
/// readable EXIF data has none.
pub(crate) fn capture_dates(path: &Path) -> Vec<String> {
    let Ok(file) = std::fs::File::open(path) else {
        return Vec::new();
    };

    let Ok(data) = exif::Reader::new().read_from_container(&mut std::io::BufReader::new(file))
    else {
        return Vec::new();
    };

    data.fields()
        .filter(|field| {
            matches!(
                field.tag,
                exif::Tag::DateTime | exif::Tag::DateTimeOriginal | exif::Tag::DateTimeDigitized
            )
        })
        .filter_map(|field| match &field.value {
            exif::Value::Ascii(values) => values.first().map(|value| {
                String::from_utf8_lossy(value)
                    .trim_end_matches('\0')
                    .trim()
                    .to_string()
            }),
            _ => None,
        })
        .collect()
}

fn ifd_size(entries: &[(u16, u16, Vec<u8>)], extra_entries: usize) -> usize {
    if entries.is_empty() && extra_entries == 0 {
        return 0;
    }

    2 + (entries.len() + extra_entries) * 12
        + 4
        + entries
            .iter()
            .filter(|(_, _, data)| data.len() > 4)
            .map(|(_, _, data)| data.len() + (data.len() & 1))
            .sum::<usize>()
}

fn serialize_ifd(entries: &[(u16, u16, Vec<u8>)], start: usize) -> Vec<u8> {
    if entries.is_empty() {
        return Vec::new();
    }

    let mut values = Vec::new();

    let mut encoded = Vec::new();

    let mut value_offset = start + 2 + entries.len() * 12 + 4;

    encoded.extend_from_slice(&(entries.len() as u16).to_le_bytes());

    for (tag, kind, data) in entries {
        encoded.extend_from_slice(&entry(*tag, *kind, data, &mut values, &mut value_offset));
    }

    encoded.extend_from_slice(&0_u32.to_le_bytes());

    encoded.extend_from_slice(&values);

    encoded
}

fn coordinate(value: f64) -> Vec<u8> {
    let value = value.abs();

    let degrees = value.floor();

    let minutes_full = (value - degrees) * 60.0;

    let minutes = minutes_full.floor();

    let seconds = (minutes_full - minutes) * 60.0;

    let mut bytes = Vec::with_capacity(24);

    bytes.extend_from_slice(&rational(degrees));

    bytes.extend_from_slice(&rational(minutes));

    bytes.extend_from_slice(&rational(seconds));

    bytes
}

fn rational(value: f64) -> Vec<u8> {
    const DENOMINATOR: u32 = 1_000_000;

    let numerator = (value * f64::from(DENOMINATOR))
        .round()
        .clamp(0.0, f64::from(u32::MAX)) as u32;

    let mut bytes = Vec::with_capacity(8);

    bytes.extend_from_slice(&numerator.to_le_bytes());

    bytes.extend_from_slice(&DENOMINATOR.to_le_bytes());

    bytes
}

/// One 12-byte IFD entry. Values longer than four bytes live in the value block
/// and the entry stores their offset instead.
fn entry(
    tag: u16, kind: u16, data: &[u8], values: &mut Vec<u8>, value_offset: &mut usize,
) -> [u8; 12] {
    if data.len() <= 4 {
        let mut inline = [0_u8; 4];

        inline[..data.len()].copy_from_slice(data);

        return entry_inline(tag, kind, component_count(kind, data), inline);
    }

    let offset = *value_offset;

    values.extend_from_slice(data);

    if data.len() % 2 == 1 {
        values.push(0);

        *value_offset += 1;
    }

    *value_offset += data.len();

    entry_inline(
        tag,
        kind,
        component_count(kind, data),
        (offset as u32).to_le_bytes(),
    )
}

fn component_count(kind: u16, data: &[u8]) -> u32 {
    match kind {
        TYPE_LONG => (data.len() / 4) as u32,
        TYPE_RATIONAL => (data.len() / 8) as u32,
        _ => data.len() as u32,
    }
}

fn entry_inline(tag: u16, kind: u16, count: u32, value: [u8; 4]) -> [u8; 12] {
    let mut bytes = [0_u8; 12];

    bytes[0..2].copy_from_slice(&tag.to_le_bytes());

    bytes[2..4].copy_from_slice(&kind.to_le_bytes());

    bytes[4..8].copy_from_slice(&count.to_le_bytes());

    bytes[8..12].copy_from_slice(&value);

    bytes
}

#[cfg(test)]
mod tests {

    use super::*;
    use chrono::TimeZone;

    fn sample_webp() -> Vec<u8> {
        let image = image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(
            8,
            6,
            image::Rgb([9, 9, 9]),
        ));

        let rgb = image.to_rgb8();

        webp::Encoder::from_rgb(rgb.as_raw(), 8, 6)
            .encode_simple(false, 80.0)
            .unwrap()
            .to_vec()
    }

    #[test]

    fn the_tiff_block_matches_what_the_importer_page_writes() {
        #[derive(serde::Deserialize)]
        struct Location {
            latitude: f64,
            longitude: f64,
        }

        #[derive(serde::Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Input {
            created_at: i64,
            location: Option<Location>,
        }

        #[derive(serde::Deserialize)]
        #[serde(rename_all = "camelCase")]
        struct Vector {
            input: Input,
            tiff_hex: String,
        }

        let vectors: Vec<Vector> =
            serde_json::from_str(include_str!("../../tests/fixtures/importer/exif.json")).unwrap();

        for vector in vectors {
            let metadata = ExifMetadata {
                created_at: Utc.timestamp_millis_opt(vector.input.created_at).single(),
                latitude: vector.input.location.as_ref().map(|l| l.latitude),
                longitude: vector.input.location.as_ref().map(|l| l.longitude),
                accuracy: None,
            };

            assert_eq!(hex::encode(tiff_block(&metadata)), vector.tiff_hex);

            let read = read_exif(&with_exif(&sample_webp(), &metadata).unwrap()).unwrap();

            assert_eq!(read.created_at, metadata.created_at);

            match (read.latitude, metadata.latitude) {
                (Some(a), Some(b)) => assert!((a - b).abs() < 1e-6),
                (None, None) => {}
                other => panic!("latitude {other:?}"),
            }

            match (read.longitude, metadata.longitude) {
                (Some(a), Some(b)) => assert!((a - b).abs() < 1e-6),
                (None, None) => {}
                other => panic!("longitude {other:?}"),
            }
        }

        // A file without EXIF reads as empty, a broken block as an error.
        assert!(read_exif(&sample_webp()).unwrap().created_at.is_none());
    }

    #[test]

    fn capture_dates_come_from_jpeg_and_webp_files() {
        let metadata = ExifMetadata {
            created_at: Utc.with_ymd_and_hms(2024, 5, 6, 7, 8, 9).single(),
            ..ExifMetadata::default()
        };

        let directory = tempfile::tempdir().unwrap();

        // A real JPEG with an APP1 EXIF segment right after its SOI marker.
        let mut encoded = Vec::new();
        image::DynamicImage::ImageRgb8(image::RgbImage::new(8, 6))
            .write_to(
                &mut std::io::Cursor::new(&mut encoded),
                image::ImageFormat::Jpeg,
            )
            .unwrap();
        let mut segment = b"Exif\0\0".to_vec();
        segment.extend(tiff_block(&metadata));
        let mut jpeg = encoded[..2].to_vec();
        jpeg.extend([0xFF, 0xE1]);
        jpeg.extend(u16::try_from(segment.len() + 2).unwrap().to_be_bytes());
        jpeg.extend(segment);
        jpeg.extend(&encoded[2..]);
        let jpeg_path = directory.path().join("photo.jpg");
        std::fs::write(&jpeg_path, jpeg).unwrap();

        let webp_path = directory.path().join("photo.webp");
        std::fs::write(&webp_path, with_exif(&sample_webp(), &metadata).unwrap()).unwrap();

        for path in [jpeg_path, webp_path] {
            let dates = capture_dates(&path);
            assert!(!dates.is_empty(), "{path:?}");
            assert!(
                dates.iter().all(|date| date == "2024:05:06 07:08:09"),
                "{dates:?}"
            );
        }

        let plain = directory.path().join("plain.webp");
        std::fs::write(&plain, sample_webp()).unwrap();
        assert!(capture_dates(&plain).is_empty());
        assert!(capture_dates(&directory.path().join("missing.jpg")).is_empty());
    }

    #[test]

    fn without_metadata_the_file_is_untouched() {
        let webp = sample_webp();

        let written = with_exif(&webp, &ExifMetadata::default()).unwrap();

        assert_eq!(written, webp);
    }

    #[test]

    fn streaming_export_matches_buffered_metadata_and_preserves_pixels() {
        let directory = tempfile::tempdir().unwrap();

        let source = directory.path().join("memory.webp");

        let destination = directory.path().join("export.webp");

        let metadata = ExifMetadata {
            created_at: Some(Utc.with_ymd_and_hms(2026, 10, 8, 12, 34, 56).unwrap()),
            latitude: Some(52.52),
            longitude: Some(13.4),
            accuracy: Some(8.5),
        };

        let transparent = image::RgbaImage::from_pixel(16, 12, image::Rgba([13, 27, 153, 127]));

        let transparent_webp = webp::Encoder::from_rgba(transparent.as_raw(), 16, 12)
            .encode_simple(false, 80.0)
            .unwrap()
            .to_vec();

        for webp in [
            sample_webp(),
            with_exif(&sample_webp(), &metadata).unwrap(),
            transparent_webp,
        ] {
            std::fs::write(&source, &webp).unwrap();

            write_with_exif(&source, &destination, &metadata).unwrap();

            let exported = std::fs::read(&destination).unwrap();

            assert_eq!(exported, with_exif(&webp, &metadata).unwrap());

            assert_eq!(
                image::load_from_memory(&exported).unwrap().to_rgba8(),
                image::load_from_memory(&webp).unwrap().to_rgba8()
            );

            assert_eq!(std::fs::read(&source).unwrap(), webp);
        }
    }

    #[test]

    fn streaming_export_preserves_extended_header_flags_and_metadata_chunks() {
        let directory = tempfile::tempdir().unwrap();

        let source = directory.path().join("memory.webp");

        let destination = directory.path().join("export.webp");

        let metadata = ExifMetadata {
            created_at: Some(Utc::now()),
            ..Default::default()
        };

        let mut webp = with_exif(&sample_webp(), &metadata).unwrap();

        // Existing flags and a chunk larger than the streaming buffers must
        // survive replacement of EXIF.
        let xmp = vec![b'a'; 1024 * 1024 + 1];

        webp[20] |= 0x04;

        write_chunk(&mut webp, b"XMP ", &xmp);

        let riff_size = (webp.len() - 8) as u32;

        webp[4..8].copy_from_slice(&riff_size.to_le_bytes());

        std::fs::write(&source, &webp).unwrap();

        write_with_exif(&source, &destination, &metadata).unwrap();

        let exported = std::fs::read(&destination).unwrap();

        assert_eq!(exported[20], webp[20]);

        assert!(parse_chunks(&exported)
            .unwrap()
            .iter()
            .any(|chunk| chunk.id == *b"XMP " && chunk.payload == xmp));
    }

    #[test]

    fn adds_an_extended_header_and_an_exif_chunk_that_still_decodes() {
        let webp = sample_webp();

        let metadata = ExifMetadata {
            created_at: Some(Utc.with_ymd_and_hms(2026, 8, 30, 12, 34, 56).unwrap()),
            ..Default::default()
        };

        let written = with_exif(&webp, &metadata).unwrap();

        let chunks = parse_chunks(&written).unwrap();

        assert_eq!(chunks[0].id, *b"VP8X", "VP8X has to come first");

        assert_eq!(chunks[0].payload[0] & FLAG_EXIF, FLAG_EXIF);

        assert_eq!(dimensions(&chunks).unwrap(), (8, 6));

        let exif = chunks
            .iter()
            .find(|chunk| chunk.id == *b"EXIF")
            .expect("EXIF chunk");

        assert_eq!(&exif.payload[0..4], b"II\x2a\x00");

        let text = b"2026:08:30 12:34:56";

        assert!(
            exif.payload
                .windows(text.len())
                .any(|window| window == text),
            "the timestamp has to be stored verbatim"
        );

        // The result must still be a readable image.
        let decoded = image::load_from_memory(&written).unwrap();

        assert_eq!((decoded.width(), decoded.height()), (8, 6));
    }

    #[test]

    fn writing_twice_replaces_rather_than_appends() {
        let metadata = ExifMetadata {
            created_at: Some(Utc.with_ymd_and_hms(2026, 1, 2, 3, 4, 5).unwrap()),
            ..Default::default()
        };

        let once = with_exif(&sample_webp(), &metadata).unwrap();

        let twice = with_exif(&once, &metadata).unwrap();

        assert_eq!(once, twice);

        let chunks = parse_chunks(&twice).unwrap();

        assert_eq!(chunks.iter().filter(|c| c.id == *b"EXIF").count(), 1);

        assert_eq!(chunks.iter().filter(|c| c.id == *b"VP8X").count(), 1);
    }

    #[test]

    fn writes_gps_metadata_and_removes_it_from_the_send_copy() {
        let metadata = ExifMetadata {
            created_at: Some(Utc.with_ymd_and_hms(2026, 9, 10, 12, 0, 0).unwrap()),
            latitude: Some(52.520_008),
            longitude: Some(13.404_954),
            accuracy: Some(8.5),
        };

        let exported = with_exif(&sample_webp(), &metadata).unwrap();

        let chunks = parse_chunks(&exported).unwrap();

        let exif = chunks
            .iter()
            .find(|chunk| chunk.id == *b"EXIF")
            .expect("EXIF chunk");

        assert!(
            exif.payload.windows(2).any(|value| value == [0x25, 0x88]),
            "IFD0 must point at a GPS IFD"
        );

        assert!(
            exif.payload.windows(2).any(|value| value == [0x02, 0x00]),
            "GPS IFD must contain latitude"
        );

        let upload = without_exif(&exported).unwrap();

        let upload_chunks = parse_chunks(&upload).unwrap();

        assert!(!upload_chunks.iter().any(|chunk| chunk.id == *b"EXIF"));

        assert_eq!(upload_chunks[0].payload[0] & FLAG_EXIF, 0);

        image::load_from_memory(&upload).expect("stripped image remains decodable");
    }
}
