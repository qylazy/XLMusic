mod fallback;

use std::{
    fs::File,
    io::{self, BufRead, BufReader, Read, Seek, SeekFrom},
    path::Path,
};

use anyhow::{Result, bail, ensure};
use lofty::{
    config::ParseOptions,
    file::{AudioFile, FileType, TaggedFile},
    probe::Probe,
};

pub(super) enum Audio {
    Tagged(TaggedFile, u64),
    Fallback(u64),
}

pub(super) fn is_candidate(path: &Path) -> bool {
    FileType::from_path(path).is_some()
        || path
            .extension()
            .and_then(|ext| ext.to_str())
            .is_some_and(|ext| {
                matches!(
                    ext.to_ascii_lowercase().as_str(),
                    "wma"
                        | "caf"
                        | "mka"
                        | "webm"
                        | "ac3"
                        | "eac3"
                        | "dts"
                        | "amr"
                        | "tta"
                        | "au"
                        | "ra"
                        | "rm"
                        | "tak"
                        | "alac"
                        | "adts"
                        | "oga"
                )
            })
}

pub(super) fn read(path: &Path) -> Result<Audio> {
    read_metadata(path, false)
}

pub(super) fn read_metadata(path: &Path, artwork: bool) -> Result<Audio> {
    let file = File::open(path)?;
    let len = file.metadata()?.len();
    let mut reader = BufReader::new(file);
    // Handle these before Lofty searches for raw MPEG sync bytes. A payload
    // within another container can also contain those byte patterns.
    if let Some(duration_ms) = fallback::read(&mut reader, len)? {
        return Ok(Audio::Fallback(duration_ms));
    }
    // QuickTime and MP4 variants can start with free space or the movie box.
    let mp4 = matches!(
        reader.fill_buf()?.get(4..8),
        Some(b"ftyp" | b"free" | b"wide" | b"moov" | b"mdat")
    );
    let options = ParseOptions::new().read_cover_art(artwork);
    let mut reader = ProbeReader {
        reader,
        remaining: 32 * 1024 * 1024,
    };
    let kind = if mp4 {
        FileType::Mp4
    } else {
        let probe = Probe::new(&mut reader).options(options).guess_file_type()?;
        probe
            .file_type()
            .ok_or_else(|| anyhow::anyhow!("Unsupported audio format"))?
    };
    reader.seek(SeekFrom::Start(0))?;
    validate(&mut reader, len, kind)?;
    let adts_duration = if kind == FileType::Aac {
        Some(adts_duration(&mut reader, len)?)
    } else {
        None
    };
    reader.seek(SeekFrom::Start(0))?;
    let audio = Probe::with_file_type(&mut reader, kind)
        .options(options)
        .read()?;
    let properties = audio.properties();
    ensure!(
        !properties.duration().is_zero()
            || (properties.sample_rate().unwrap_or(0) > 0
                && properties.channels().unwrap_or(0) > 0),
        "Missing audio stream properties"
    );
    let duration_ms = adts_duration.unwrap_or(properties.duration().as_millis().try_into()?);
    Ok(Audio::Tagged(audio, duration_ms))
}

// Keep random access across large audio files while limiting how much metadata
// and audio Lofty can read. Lofty also limits allocations for individual tags.
struct ProbeReader {
    reader: BufReader<File>,
    remaining: usize,
}

impl Read for ProbeReader {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if buf.is_empty() {
            return Ok(0);
        }
        if self.remaining == 0 {
            return Err(io::Error::other("Audio metadata read limit exceeded"));
        }
        let limit = buf.len().min(self.remaining);
        let count = self.reader.read(&mut buf[..limit])?;
        self.remaining -= count;
        Ok(count)
    }
}

impl Seek for ProbeReader {
    fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
        self.reader.seek(position)
    }

    fn stream_position(&mut self) -> io::Result<u64> {
        self.reader.stream_position()
    }

    fn seek_relative(&mut self, offset: i64) -> io::Result<()> {
        self.reader.seek_relative(offset)
    }
}

fn validate(reader: &mut ProbeReader, len: u64, kind: FileType) -> Result<()> {
    match kind {
        FileType::Wav | FileType::Aiff => validate_iff(reader, len, kind == FileType::Wav),
        FileType::Dff => {
            let head = at::<16>(reader, 0)?;
            end_at(12, u64::from_be_bytes(head[4..12].try_into()?), len)?;
            Ok(())
        }
        FileType::Dsf => validate_dsf(reader, len),
        FileType::Flac => validate_flac(reader, len),
        FileType::Mp4 => validate_mp4(reader, len),
        FileType::WavPack => {
            let head = at::<32>(reader, 0)?;
            let block = u64::from(u32::from_le_bytes(head[4..8].try_into()?));
            ensure!(block > 24, "Empty WavPack block");
            end_at(8, block, len)?;
            Ok(())
        }
        _ => Ok(()),
    }
}

fn validate_iff(reader: &mut ProbeReader, len: u64, wav: bool) -> Result<()> {
    let size = |bytes: [u8; 4]| {
        u64::from(if wav {
            u32::from_le_bytes(bytes)
        } else {
            u32::from_be_bytes(bytes)
        })
    };
    let header = at::<12>(reader, 0)?;
    let end = end_at(8, size(header[4..8].try_into()?), len)?;
    let mut offset = 12;
    let mut has_audio = false;
    while offset < end {
        let header = at::<8>(reader, offset)?;
        let payload = size(header[4..8].try_into()?);
        let start = offset + 8;
        offset = end_at(start, payload, end)?;
        if wav && &header[..4] == b"data" && payload > 0 {
            has_audio = true;
        }
        if !wav && &header[..4] == b"SSND" && payload > 8 {
            let sound_offset = u64::from(u32::from_be_bytes(at::<4>(reader, start)?));
            has_audio |= sound_offset < payload - 8;
        }
        // A few encoders omit padding on the final odd-length chunk.
        if offset < end {
            offset += payload % 2;
        }
    }
    ensure!(has_audio, "Missing audio data chunk");
    Ok(())
}

fn validate_dsf(reader: &mut ProbeReader, len: u64) -> Result<()> {
    let head = at::<92>(reader, 0)?;
    let end = u64::from_le_bytes(head[12..20].try_into()?);
    let tags = u64::from_le_bytes(head[20..28].try_into()?);
    let data = u64::from_le_bytes(head[84..92].try_into()?);
    let channels = u64::from(u32::from_le_bytes(head[52..56].try_into()?));
    let samples = u64::from_le_bytes(head[64..72].try_into()?);
    let bits = u32::from_le_bytes(head[60..64].try_into()?);
    let data_end = end_at(80, data, end)?;
    ensure!(
        end <= len
            && head[44..48] == [0; 4]
            && head[56..60] != [0; 4]
            && &head[80..84] == b"data"
            && data > 12
            && (tags == 0 || (data_end..end).contains(&tags))
            && matches!(bits, 1 | 8)
            && channels > 0
            && samples > 0,
        "Invalid DSF audio data"
    );
    ensure!(
        samples.div_ceil(8) <= (data - 12) / channels,
        "Truncated DSF audio data"
    );
    Ok(())
}

fn validate_flac(reader: &mut ProbeReader, len: u64) -> Result<()> {
    let start = after_id3(reader)?;
    ensure!(
        at::<4>(reader, start)? == *b"fLaC",
        "Invalid FLAC stream marker"
    );
    let mut offset = start + 4;
    loop {
        let [kind, a, b, c] = at::<4>(reader, offset)?;
        offset = end_at(offset + 4, u64::from(u32::from_be_bytes([0, a, b, c])), len)?;
        if kind & 0x80 != 0 {
            break;
        }
    }
    let [a, b, _, _, _, _] = at::<6>(reader, offset)?;
    ensure!(a == 0xff && b & 0xfe == 0xf8, "Missing FLAC audio frame");
    Ok(())
}

fn after_id3(reader: &mut ProbeReader) -> Result<u64> {
    let header = at::<10>(reader, 0)?;
    if &header[..3] == b"ID3" {
        ensure!(
            header[6..10].iter().all(|byte| *byte < 128),
            "Invalid ID3 tag size"
        );
        let size = header[6..10]
            .iter()
            .fold(0, |n, byte| (n << 7) | u64::from(*byte));
        let footer = if header[3] == 4 && header[5] & 0x10 != 0 {
            10
        } else {
            0
        };
        Ok(10 + size + footer)
    } else {
        Ok(0)
    }
}

// ADTS frames can have very different sizes. Count samples from the frame
// headers and leave the duration unknown if the stream exceeds the scan limit
// or uses a layout that this pass does not recognize.
fn adts_duration(reader: &mut ProbeReader, len: u64) -> Result<u64> {
    const RATES: [u32; 13] = [
        96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350,
    ];
    let mut offset = after_id3(reader)?;
    let end = if len >= 128 && &at::<3>(reader, len - 128)? == b"TAG" {
        len - 128
    } else {
        len
    };
    reader.seek(SeekFrom::Start(offset))?;
    let mut duration_ns = 0;
    for _ in 0..131_072 {
        if offset == end {
            return Ok(duration_ns / 1_000_000);
        }
        let mut bytes = [0; 7];
        reader.read_exact(&mut bytes)?;
        if bytes[0] != 0xff || bytes[1] & 0xf6 != 0xf0 {
            return Ok(0);
        }
        let rate = *RATES
            .get(usize::from((bytes[2] >> 2) & 15))
            .ok_or_else(|| anyhow::anyhow!("Invalid ADTS sample rate"))?;
        let size =
            (u64::from(bytes[3] & 3) << 11) | (u64::from(bytes[4]) << 3) | u64::from(bytes[5] >> 5);
        let header_len = if bytes[1] & 1 == 0 { 9 } else { 7 };
        ensure!(size > header_len, "Empty ADTS frame");
        offset = end_at(offset, size, end)?;
        duration_ns += (1 + u64::from(bytes[6] & 3)) * 1024 * 1_000_000_000 / u64::from(rate);
        reader.seek_relative((size - 7) as i64)?;
    }
    Ok(0)
}

fn validate_mp4(reader: &mut ProbeReader, len: u64) -> Result<()> {
    let mut offset = 0;
    let mut audio_data = false;
    let mut movie = false;
    while offset < len {
        let header = at::<8>(reader, offset)?;
        let (size, header_size) = match u32::from_be_bytes(header[..4].try_into()?) {
            0 => (len - offset, 8),
            1 => (u64::from_be_bytes(at::<8>(reader, offset + 8)?), 16),
            size => (u64::from(size), 8),
        };
        ensure!(size >= header_size, "Invalid MP4 box size");
        offset = end_at(offset, size, len)?;
        audio_data |= &header[4..] == b"mdat" && size > header_size;
        movie |= &header[4..] == b"moov";
    }
    ensure!(movie && audio_data, "Missing MP4 movie or media data");
    // Lofty checks for a sound track inside the movie box.
    Ok(())
}

fn at<const N: usize>(reader: &mut (impl Read + Seek), offset: u64) -> io::Result<[u8; N]> {
    reader.seek(SeekFrom::Start(offset))?;
    let mut bytes = [0; N];
    reader.read_exact(&mut bytes)?;
    Ok(bytes)
}

fn end_at(start: u64, size: u64, limit: u64) -> Result<u64> {
    match start.checked_add(size) {
        Some(end) if end <= limit => Ok(end),
        _ => bail!("Truncated audio data or invalid size"),
    }
}
