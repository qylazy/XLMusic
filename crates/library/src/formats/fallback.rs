// These formats have no Lofty reader. Check stream structures before
// indexing them. A zero duration leaves timing to the playback backend.
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom};

use anyhow::{Result, bail, ensure};

use super::{at, end_at};

pub(super) fn read<R: Read + Seek>(reader: &mut BufReader<R>, len: u64) -> Result<Option<u64>> {
    let head = reader.fill_buf()?;
    Ok(Some(match head {
        [0x30, 0x26, 0xb2, 0x75, ..] => asf(reader, len)?,
        [0x1a, 0x45, 0xdf, 0xa3, ..] => matroska(reader, len)?,
        [b'c', b'a', b'f', b'f', ..] => caf(reader, len)?,
        [b'.', b's', b'n', b'd', ..] => au(reader, len)?,
        [b'T', b'T', b'A', b'1', ..] => tta(reader, len)?,
        [b't', b'B', b'a', b'K', ..] => tak(reader, len)?,
        [b'.', b'R', b'M', b'F' | b'P', ..] => real_media(reader, len)?,
        [b'.', b'r', b'a', 0xfd, ..] => real_audio(reader, len)?,
        [0x0b, 0x77, ..] => dolby(reader, len)?,
        [0x7f, 0xfe, 0x80, 0x01, ..] => dts(reader, len, false)?,
        [0xfe, 0x7f, 0x01, 0x80, ..] => dts(reader, len, true)?,
        [b'#', b'!', b'A', b'M', b'R', ..] => amr(head)?,
        _ => return Ok(None),
    }))
}

fn asf(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    const HEADER: [u8; 16] = [
        0x30, 0x26, 0xb2, 0x75, 0x8e, 0x66, 0xcf, 0x11, 0xa6, 0xd9, 0, 0xaa, 0, 0x62, 0xce, 0x6c,
    ];
    const STREAM: [u8; 16] = [
        0x91, 7, 0xdc, 0xb7, 0xb7, 0xa9, 0xcf, 0x11, 0x8e, 0xe6, 0, 0xc0, 0x0c, 0x20, 0x53, 0x65,
    ];
    const AUDIO: [u8; 16] = [
        0x40, 0x9e, 0x69, 0xf8, 0x4d, 0x5b, 0xcf, 0x11, 0xa8, 0xfd, 0, 0x80, 0x5f, 0x5c, 0x44, 0x2b,
    ];
    const PROPERTIES: [u8; 16] = [
        0xa1, 0xdc, 0xab, 0x8c, 0x47, 0xa9, 0xcf, 0x11, 0x8e, 0xe4, 0, 0xc0, 0x0c, 0x20, 0x53, 0x65,
    ];
    const DATA: [u8; 16] = [
        0x36, 0x26, 0xb2, 0x75, 0x8e, 0x66, 0xcf, 0x11, 0xa6, 0xd9, 0, 0xaa, 0, 0x62, 0xce, 0x6c,
    ];

    let header = at::<30>(reader, 0)?;
    let end = u64::from_le_bytes(header[16..24].try_into()?);
    ensure!(
        header[..16] == HEADER && (30..len).contains(&end),
        "Invalid ASF header"
    );
    let mut offset = 30;
    let mut audio = false;
    let mut duration = 0;
    for _ in 0..1024 {
        if offset == end {
            break;
        }
        let header = at::<24>(reader, offset)?;
        let size = u64::from_le_bytes(header[16..].try_into()?);
        let next = end_at(offset, size, end)?;
        ensure!(size >= 24, "Invalid ASF object size");
        if header[..16] == STREAM && size >= 94 {
            audio |= at::<16>(reader, offset + 24)? == AUDIO;
        }
        if header[..16] == PROPERTIES && size >= 104 {
            let timing = at::<24>(reader, offset + 64)?;
            let play = u64::from_le_bytes(timing[..8].try_into()?);
            let preroll = u64::from_le_bytes(timing[16..].try_into()?);
            duration = (play / 10_000).saturating_sub(preroll);
        }
        offset = next;
    }
    let data = at::<24>(reader, end)?;
    let size = u64::from_le_bytes(data[16..].try_into()?);
    ensure!(
        offset == end && audio && data[..16] == DATA && size > 50,
        "Missing ASF audio data"
    );
    end_at(end, size, len)?;
    Ok(duration)
}

fn caf(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let head = at::<52>(reader, 0)?;
    ensure!(
        head[4..6] == [0, 1]
            && &head[8..12] == b"desc"
            && u64::from_be_bytes(head[12..20].try_into()?) == 32,
        "Invalid CAF audio description"
    );
    let rate = f64::from_be_bytes(head[20..28].try_into()?);
    let bytes_per_packet = u32::from_be_bytes(head[36..40].try_into()?);
    let frames_per_packet = u32::from_be_bytes(head[40..44].try_into()?);
    let channels = u32::from_be_bytes(head[44..48].try_into()?);
    ensure!(
        rate.is_finite() && rate > 0.0 && channels > 0 && head[28..32] != [0; 4],
        "Invalid CAF stream properties"
    );
    let mut offset = 52;
    for _ in 0..1024 {
        let head = at::<12>(reader, offset)?;
        let size = u64::from_be_bytes(head[4..].try_into()?);
        offset = end_at(offset, 12, len)?;
        if &head[..4] == b"data" {
            // Streaming CAF writers can leave the data chunk open-ended.
            let size = if size == u64::MAX { len - offset } else { size };
            end_at(offset, size, len)?;
            ensure!(size > 4, "Empty CAF audio data");
            if bytes_per_packet == 0 {
                return Ok(0);
            }
            let packets = (size - 4) / u64::from(bytes_per_packet);
            ensure!(packets > 0, "Missing CAF audio packet");
            return Ok((packets as f64 * f64::from(frames_per_packet) * 1000.0 / rate) as u64);
        }
        offset = end_at(offset, size, len)?;
    }
    bail!("Missing CAF audio data")
}

fn au(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let head = at::<24>(reader, 0)?;
    let offset = u64::from(u32::from_be_bytes(head[4..8].try_into()?));
    let size = u32::from_be_bytes(head[8..12].try_into()?);
    let encoding = u32::from_be_bytes(head[12..16].try_into()?);
    let rate = u64::from(u32::from_be_bytes(head[16..20].try_into()?));
    let channels = u64::from(u32::from_be_bytes(head[20..24].try_into()?));
    ensure!(
        (24..len).contains(&offset) && rate > 0 && channels > 0,
        "Invalid AU stream properties"
    );
    let bytes = if size == u32::MAX {
        len - offset
    } else {
        u64::from(size)
    };
    end_at(offset, bytes, len)?;
    let width = match encoding {
        1 | 2 | 27 => 1,
        3 => 2,
        4 => 3,
        5 | 6 => 4,
        7 => 8,
        23..=26 if bytes > 0 => return Ok(0), // G.72x ADPCM
        _ => bail!("Unsupported AU encoding"),
    };
    let samples = bytes / (channels * width);
    ensure!(samples > 0, "Empty AU audio data");
    Ok((u128::from(samples) * 1000 / u128::from(rate)).min(i64::MAX as u128) as u64)
}

fn tta(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let head = at::<22>(reader, 0)?;
    let format = u16::from_le_bytes(head[4..6].try_into()?);
    let channels = u16::from_le_bytes(head[6..8].try_into()?);
    let bits = u16::from_le_bytes(head[8..10].try_into()?);
    let rate = u64::from(u32::from_le_bytes(head[10..14].try_into()?));
    let samples = u64::from(u32::from_le_bytes(head[14..18].try_into()?));
    let frame_samples = rate * 256 / 245;
    ensure!(
        format == 1
            && channels > 0
            && matches!(bits, 8 | 16 | 24)
            && frame_samples > 0
            && samples > 0,
        "Invalid TTA stream properties"
    );
    let index_len = samples.div_ceil(frame_samples) * 4 + 4;
    let start = end_at(22, index_len, len)?;
    let first = u64::from(u32::from_le_bytes(at::<4>(reader, 22)?));
    ensure!(first > 4, "Empty TTA audio frame");
    end_at(start, first, len)?;
    Ok(samples * 1000 / rate)
}

fn dolby(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let [_, _, a, b, c, d] = at::<6>(reader, 0)?;
    let size = match d >> 3 {
        0..=10 => {
            let bitrate = [
                32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 576,
                640,
            ];
            let code = usize::from(c & 0x3f);
            let rate = u64::from(
                *bitrate
                    .get(code / 2)
                    .ok_or_else(|| anyhow::anyhow!("Invalid AC-3 frame size"))?
                    as u16,
            );
            match c >> 6 {
                0 => rate * 4,
                1 => (rate * 320 / 147 + (code % 2) as u64) * 2,
                2 => rate * 6,
                _ => bail!("Invalid AC-3 sample rate"),
            }
        }
        11..=16 => 2 * (1 + u64::from(u16::from_be_bytes([a & 7, b]))),
        _ => bail!("Invalid Dolby audio version"),
    };
    ensure!(size > 6, "Empty Dolby audio frame");
    complete_sync_frame(reader, len, size, [0x0b, 0x77])?;
    Ok(0)
}

fn dts(reader: &mut (impl Read + Seek), len: u64, little_endian: bool) -> Result<u64> {
    let mut head = at::<8>(reader, 0)?;
    let sync: [u8; 4] = head[..4].try_into()?;
    if little_endian {
        for pair in head.as_chunks_mut::<2>().0 {
            pair.swap(0, 1);
        }
    }
    let size = (u64::from(head[5] & 3) << 12) | (u64::from(head[6]) << 4) | u64::from(head[7] >> 4);
    ensure!(size >= 95, "Invalid DTS frame size");
    complete_sync_frame(reader, len, size + 1, sync)?;
    Ok(0)
}

fn complete_sync_frame<const N: usize>(
    reader: &mut (impl Read + Seek),
    len: u64,
    size: u64,
    sync: [u8; N],
) -> Result<()> {
    end_at(0, size, len)?;
    ensure!(
        size == len || at::<N>(reader, size)? == sync,
        "Missing next audio frame"
    );
    Ok(())
}

fn amr(head: &[u8]) -> Result<u64> {
    let (data, lengths) = if let Some(data) = head.strip_prefix(b"#!AMR\n") {
        (data, [13, 14, 16, 18, 20, 21, 27, 32, 6, 0])
    } else if let Some(data) = head.strip_prefix(b"#!AMR-WB\n") {
        (data, [18, 24, 33, 37, 41, 47, 51, 59, 61, 6])
    } else {
        bail!("Unsupported AMR stream header");
    };
    let first = *data
        .first()
        .ok_or_else(|| anyhow::anyhow!("Missing AMR frame"))?;
    let size = lengths
        .get(usize::from((first >> 3) & 15))
        .copied()
        .unwrap_or(0);
    ensure!(
        first & 0x83 == 0 && size > 0 && data.len() >= size,
        "Invalid AMR frame"
    );
    Ok(0)
}

fn matroska(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let (_, _, header_end) = element(reader, 0, len)?;
    let (id, segment, end) = element(reader, header_end, len)?;
    ensure!(id == 0x18538067, "Missing Matroska segment");
    let mut offset = segment;
    let mut audio = false;
    let mut cluster = false;
    for _ in 0..1024 {
        if offset >= end {
            break;
        }
        let (id, start, next) = element(reader, offset, end)?;
        if id == 0x1654ae6b {
            audio = audio_tracks(reader, start, next)?;
        } else if id == 0x1f43b675 {
            cluster = next > start;
        }
        if audio && cluster {
            return Ok(0);
        }
        offset = next;
    }
    bail!("Missing Matroska audio track or media data")
}

fn audio_tracks(reader: &mut (impl Read + Seek), mut offset: u64, end: u64) -> Result<bool> {
    for _ in 0..128 {
        if offset >= end {
            break;
        }
        let (id, mut field, next) = element(reader, offset, end)?;
        if id == 0xae {
            for _ in 0..128 {
                if field >= next {
                    break;
                }
                let (id, start, field_end) = element(reader, field, next)?;
                if id == 0x83 && field_end - start == 1 && at::<1>(reader, start)? == [2] {
                    return Ok(true);
                }
                field = field_end;
            }
        }
        offset = next;
    }
    Ok(false)
}

fn element(reader: &mut (impl Read + Seek), offset: u64, limit: u64) -> Result<(u64, u64, u64)> {
    fn vint(reader: &mut impl Read, max: u32, keep_marker: bool) -> Result<(u64, u32)> {
        let mut first = [0];
        reader.read_exact(&mut first)?;
        let width = first[0].leading_zeros() + 1;
        ensure!(width <= max, "Invalid EBML integer width");
        let mut value = if keep_marker {
            first[0]
        } else {
            first[0] & !(0x80 >> (width - 1))
        } as u64;
        for _ in 1..width {
            reader.read_exact(&mut first)?;
            value = (value << 8) | u64::from(first[0]);
        }
        Ok((value, width))
    }

    reader.seek(SeekFrom::Start(offset))?;
    let (id, id_width) = vint(reader, 4, true)?;
    let (size, size_width) = vint(reader, 8, false)?;
    let start = end_at(offset, u64::from(id_width + size_width), limit)?;
    let end = if size == (1 << (size_width * 7)) - 1 && matches!(id, 0x18538067 | 0x1f43b675) {
        limit
    } else {
        end_at(start, size, limit)?
    };
    Ok((id, start, end))
}

fn tak(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let mut offset = 4;
    let mut stream_info = false;
    for _ in 0..1024 {
        let [kind, a, b, c] = at::<4>(reader, offset)?;
        let size = u64::from(u32::from_le_bytes([a, b, c, 0]));
        offset = end_at(offset + 4, size, len)?;
        match kind & 0x7f {
            1 => stream_info = size >= 13,
            0 => {
                ensure!(
                    size == 0
                        && stream_info
                        && len - offset > 8
                        && at::<2>(reader, offset)? == [0xff, 0xa0],
                    "Missing TAK stream info or audio frame"
                );
                return Ok(0);
            }
            _ => {}
        }
    }
    bail!("Missing TAK audio data")
}

fn real_media(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let mut offset = 0;
    let mut audio_duration = None;
    for _ in 0..1024 {
        let header = at::<10>(reader, offset)?;
        let size = u64::from(u32::from_be_bytes(header[4..8].try_into()?));
        ensure!(size >= 10, "Invalid RealMedia object size");
        if &header[..4] == b"DATA" {
            // FFmpeg's RM muxer can include the object header twice in
            // the DATA size. Also require a complete packet in the file.
            end_at(offset, size, len.saturating_add(10))?;
            let packet_offset = end_at(offset, 18, len)?;
            let header = at::<4>(reader, packet_offset)?;
            let packet_size = u64::from(u16::from_be_bytes(header[2..].try_into()?));
            ensure!(
                packet_size > 12 && packet_size <= size.saturating_sub(18),
                "Invalid RealMedia packet"
            );
            end_at(packet_offset, packet_size, len)?;
            return audio_duration.ok_or_else(|| anyhow::anyhow!("Missing RealMedia audio track"));
        }
        let next = end_at(offset, size, len)?;
        match &header[..4] {
            b"MDPR" if size >= 50 => {
                let fields = at::<5>(reader, offset + 36)?;
                let mime = end_at(offset + 41, u64::from(fields[4]), next)?;
                let codec_size = end_at(mime + 1, u64::from(at::<1>(reader, mime)?[0]), next)?;
                end_at(codec_size, 8, next)?;
                let data = at::<8>(reader, codec_size)?;
                let size = u64::from(u32::from_be_bytes(data[..4].try_into()?));
                end_at(codec_size + 4, size, next)?;
                if size > 4 && matches!(&data[4..], b".ra\xfd" | b"LSD:") {
                    audio_duration = Some(u64::from(u32::from_be_bytes(fields[..4].try_into()?)));
                }
            }
            _ => {}
        }
        offset = next;
    }
    bail!("Missing RealMedia audio data")
}

fn real_audio(reader: &mut (impl Read + Seek), len: u64) -> Result<u64> {
    let header = at::<22>(reader, 0)?;
    match u16::from_be_bytes(header[4..6].try_into()?) {
        3 => {
            let size = u64::from(u16::from_be_bytes(header[6..8].try_into()?));
            ensure!(size >= 14, "Invalid RealAudio header size");
            end_at(8 + size, 20, len)?;
        }
        4 | 5 => {
            let size = u64::from(u32::from_be_bytes(header[18..22].try_into()?));
            ensure!(
                matches!(&header[8..12], b".ra4" | b".ra5") && len > 60 && size < len,
                "Invalid RealAudio header"
            );
        }
        _ => bail!("Unsupported RealAudio version"),
    }
    Ok(0)
}
