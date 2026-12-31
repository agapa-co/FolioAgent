use std::collections::HashMap;
use std::io::{Cursor, Read, Seek};

use folio_core::FolioError;
use quick_xml::events::Event;
use quick_xml::{Reader, XmlVersion};
use zip::{ZipArchive, ZipReadOptions};

/// Default maximum cumulative uncompressed bytes read across all entries (250 MB).
pub const DEFAULT_MAX_TOTAL_DECOMPRESSED_BYTES: u64 = 250 * 1024 * 1024;
/// Default maximum uncompressed bytes read from any single entry (128 MB).
pub const DEFAULT_MAX_ENTRY_DECOMPRESSED_BYTES: u64 = 128 * 1024 * 1024;
/// Default maximum ZIP entry count before refusing an adversarial archive.
pub const DEFAULT_MAX_ZIP_ENTRIES: usize = 5000;
/// Maximum allowed inflation ratio on large entries (> 2 MB uncompressed).
pub const MAX_SUSPICIOUS_COMPRESSION_RATIO: u64 = 150;

/// Security-hardened streaming ZIP/OOXML/EPUB archive reader.
///
/// Enforces OLE2 encrypted container rejection, entry count caps, path-traversal (`..`)
/// rejection, password-protection (`EncryptionInfo`/`EncryptedPackage`) rejection, declared
/// AND streaming actual inflated byte caps, and 150x compression-ratio zip-bomb defenses.
pub struct SafeZipArchive<R: Read + Seek> {
    format: String,
    locator: Option<String>,
    compressed_len: u64,
    max_total_decompressed_bytes: u64,
    max_entry_decompressed_bytes: u64,
    total_extracted_bytes: u64,
    archive: ZipArchive<R>,
    /// Case-insensitive normalized path -> raw zip entry index.
    entries_by_lower_path: HashMap<String, usize>,
    normalized_paths: Vec<String>,
}

impl<'a> SafeZipArchive<Cursor<&'a [u8]>> {
    pub fn open_bytes(
        bytes: &'a [u8],
        format: &str,
        format_label: &str,
        max_bytes: u64,
        locator: Option<&str>,
        ole2_message: Option<&str>,
    ) -> Result<Self, FolioError> {
        Self::open_bytes_with_limits(
            bytes,
            format,
            format_label,
            max_bytes,
            DEFAULT_MAX_TOTAL_DECOMPRESSED_BYTES,
            DEFAULT_MAX_ENTRY_DECOMPRESSED_BYTES,
            DEFAULT_MAX_ZIP_ENTRIES,
            locator,
            ole2_message,
        )
    }

    #[allow(clippy::too_many_arguments)]
    pub fn open_bytes_with_limits(
        bytes: &'a [u8],
        format: &str,
        format_label: &str,
        max_bytes: u64,
        max_total_decompressed: u64,
        max_entry_decompressed: u64,
        max_zip_entries: usize,
        locator: Option<&str>,
        ole2_message: Option<&str>,
    ) -> Result<Self, FolioError> {
        let loc = locator.map(|s| s.to_string());
        let fmt = Some(format.to_string());

        if bytes.is_empty() {
            return Err(FolioError::parse(
                format!("{format_label} file is empty."),
                loc,
                fmt,
            ));
        }
        if max_bytes > 0 && (bytes.len() as u64) > max_bytes {
            let limit_mb = (max_bytes as f64) / (1024.0 * 1024.0);
            return Err(FolioError::parse(
                format!("{format_label} exceeds the {limit_mb:.1} MB size limit."),
                loc,
                fmt,
            ));
        }
        if has_ole2_header(bytes) {
            return Err(FolioError::parse(
                ole2_message.unwrap_or(
                    "File is password-protected or uses a legacy binary format that cannot be indexed.",
                ),
                loc,
                fmt,
            ));
        }
        if !has_zip_header(bytes) {
            return Err(FolioError::parse(
                format!("File is not a valid {format_label} archive."),
                loc,
                fmt,
            ));
        }

        Self::open_reader_with_limits(
            Cursor::new(bytes),
            bytes.len() as u64,
            format,
            format_label,
            max_bytes,
            max_total_decompressed,
            max_entry_decompressed,
            max_zip_entries,
            locator,
        )
    }
}

impl<R: Read + Seek> SafeZipArchive<R> {
    #[allow(clippy::too_many_arguments)]
    pub fn open_reader_with_limits(
        reader: R,
        compressed_len: u64,
        format: &str,
        format_label: &str,
        max_bytes: u64,
        max_total_decompressed: u64,
        max_entry_decompressed: u64,
        max_zip_entries: usize,
        locator: Option<&str>,
    ) -> Result<Self, FolioError> {
        let loc = locator.map(|s| s.to_string());
        let fmt = Some(format.to_string());

        let effective_total_cap =
            if max_bytes == 0 && compressed_len.saturating_mul(10) > max_total_decompressed {
                compressed_len.saturating_mul(10)
            } else {
                max_total_decompressed
            };
        let effective_entry_cap =
            if max_bytes == 0 && compressed_len.saturating_mul(5) > max_entry_decompressed {
                compressed_len.saturating_mul(5)
            } else {
                max_entry_decompressed
            };

        let mut archive = ZipArchive::new(reader).map_err(|_| {
            FolioError::parse(
                format!("{format_label} archive is corrupted or unreadable."),
                loc.clone(),
                fmt.clone(),
            )
        })?;

        if archive.len() > max_zip_entries {
            return Err(FolioError::security(
                format!(
                    "{format_label} archive contains too many entries ({} > {max_zip_entries}) and was rejected for safety.",
                    archive.len()
                ),
                loc,
                fmt,
            ));
        }

        archive.validate_header_consistency().map_err(|e| {
            FolioError::security(
                format!("{format_label} archive failed ZIP header consistency validation: {e}"),
                loc.clone(),
                fmt.clone(),
            )
        })?;

        let mut entries_by_lower_path = HashMap::with_capacity(archive.len());
        let mut normalized_paths = Vec::with_capacity(archive.len());
        let mut declared_total: u64 = 0;

        for idx in 0..archive.len() {
            let entry = archive.by_index_raw(idx).map_err(|_| {
                FolioError::parse(
                    format!("{format_label} archive is corrupted or unreadable."),
                    loc.clone(),
                    fmt.clone(),
                )
            })?;
            if entry.is_symlink() {
                return Err(FolioError::security(
                    format!(
                        "{format_label} archive contains a symbolic link entry and was rejected."
                    ),
                    loc.clone(),
                    fmt.clone(),
                ));
            }
            let entry_name = entry.name().map_err(|_| {
                FolioError::parse(
                    format!("{format_label} archive is corrupted or unreadable."),
                    loc.clone(),
                    fmt.clone(),
                )
            })?;
            let normalized = normalize_zip_path(entry_name.as_ref()).ok_or_else(|| {
                FolioError::security(
                    format!(
                        "{format_label} archive contains an unsafe path entry and was rejected."
                    ),
                    loc.clone(),
                    fmt.clone(),
                )
            })?;
            let size = entry.size();
            declared_total = declared_total.saturating_add(size);
            if declared_total > effective_total_cap.saturating_mul(4) {
                return Err(FolioError::security(
                    format!(
                        "{format_label} archive exceeds safe decompressed size limits (possible zip bomb)."
                    ),
                    loc,
                    fmt,
                ));
            }
            let lower = normalized.to_ascii_lowercase();
            entries_by_lower_path.insert(lower, idx);
            normalized_paths.push(normalized);
        }

        if entries_by_lower_path.contains_key("encryptioninfo")
            || entries_by_lower_path.contains_key("encryptedpackage")
        {
            return Err(FolioError::parse(
                format!("{format_label} document is password-protected and cannot be indexed."),
                loc,
                fmt,
            ));
        }

        Ok(Self {
            format: format.to_string(),
            locator: loc,
            compressed_len,
            max_total_decompressed_bytes: effective_total_cap,
            max_entry_decompressed_bytes: effective_entry_cap,
            total_extracted_bytes: 0,
            archive,
            entries_by_lower_path,
            normalized_paths,
        })
    }

    pub fn paths(&self) -> &[String] {
        &self.normalized_paths
    }

    pub fn contains_path(&self, path: &str) -> bool {
        normalize_zip_path(path)
            .map(|norm| {
                self.entries_by_lower_path
                    .contains_key(&norm.to_ascii_lowercase())
            })
            .unwrap_or(false)
    }

    /// Reads raw bytes from `path` (case-insensitive) while enforcing streaming zip-bomb limits.
    pub fn read_bytes(&mut self, path: &str) -> Result<Option<Vec<u8>>, FolioError> {
        let Some(norm) = normalize_zip_path(path) else {
            return Ok(None);
        };
        let Some(&idx) = self.entries_by_lower_path.get(&norm.to_ascii_lowercase()) else {
            return Ok(None);
        };

        let remaining = self
            .max_total_decompressed_bytes
            .saturating_sub(self.total_extracted_bytes);
        let entry_cap = remaining.min(self.max_entry_decompressed_bytes);
        if entry_cap == 0 {
            return Err(FolioError::security(
                format!(
                    "{} archive exceeds maximum safe decompressed size.",
                    self.format.to_ascii_uppercase()
                ),
                self.locator.clone(),
                Some(self.format.clone()),
            ));
        }

        let mut entry = self
            .archive
            .by_index_with_options(idx, ZipReadOptions::new().enforce_header_consistency(true))
            .map_err(|e| {
                FolioError::parse(
                    format!(
                        "Failed to decompress {} entry \"{path}\": {e}",
                        self.format.to_ascii_uppercase()
                    ),
                    self.locator.clone(),
                    Some(self.format.clone()),
                )
            })?;

        let declared = entry.size();
        if declared > entry_cap {
            let entry_name = entry
                .name()
                .map(|n| n.into_owned())
                .unwrap_or_else(|_| path.to_string());
            return Err(FolioError::security(
                format!(
                    "{} entry \"{}\" exceeds the safe decompressed size limit.",
                    self.format.to_ascii_uppercase(),
                    entry_name
                ),
                self.locator.clone(),
                Some(self.format.clone()),
            ));
        }

        if declared > 2 * 1024 * 1024
            && self.compressed_len > 0
            && (declared / self.compressed_len) > MAX_SUSPICIOUS_COMPRESSION_RATIO
        {
            return Err(FolioError::security(
                format!(
                    "{} archive has an unsafe compression ratio and was rejected.",
                    self.format.to_ascii_uppercase()
                ),
                self.locator.clone(),
                Some(self.format.clone()),
            ));
        }

        // Stream decompression with a hard byte cap so forged ZIP headers cannot trigger OOM.
        let mut out = Vec::with_capacity((declared as usize).min(64 * 1024));
        let mut chunk = [0u8; 32 * 1024];
        let mut read_total: u64 = 0;

        loop {
            let n = entry.read(&mut chunk).map_err(|e| {
                FolioError::parse(
                    format!(
                        "Failed to decompress {} entry \"{path}\": {e}",
                        self.format.to_ascii_uppercase()
                    ),
                    self.locator.clone(),
                    Some(self.format.clone()),
                )
            })?;
            if n == 0 {
                break;
            }
            read_total = read_total.saturating_add(n as u64);
            if read_total > entry_cap {
                return Err(FolioError::security(
                    format!(
                        "{} archive exceeds safe decompressed size limit (possible zip bomb).",
                        self.format.to_ascii_uppercase()
                    ),
                    self.locator.clone(),
                    Some(self.format.clone()),
                ));
            }
            if read_total > 2 * 1024 * 1024
                && self.compressed_len > 0
                && (read_total / self.compressed_len) > MAX_SUSPICIOUS_COMPRESSION_RATIO
            {
                return Err(FolioError::security(
                    format!(
                        "{} archive has an unsafe compression ratio and was rejected.",
                        self.format.to_ascii_uppercase()
                    ),
                    self.locator.clone(),
                    Some(self.format.clone()),
                ));
            }
            out.extend_from_slice(&chunk[..n]);
        }

        self.total_extracted_bytes = self.total_extracted_bytes.saturating_add(read_total);
        Ok(Some(out))
    }

    /// Reads a UTF-8 text/XML entry (lossy replacement on malformed bytes, matching Dart `allowMalformed: true`).
    pub fn read_utf8(&mut self, path: &str) -> Result<Option<String>, FolioError> {
        let Some(bytes) = self.read_bytes(path)? else {
            return Ok(None);
        };
        Ok(Some(match String::from_utf8(bytes) {
            Ok(s) => s,
            Err(err) => String::from_utf8_lossy(err.as_bytes()).into_owned(),
        }))
    }
}

pub fn has_zip_header(bytes: &[u8]) -> bool {
    bytes.len() >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B
}

pub fn has_ole2_header(bytes: &[u8]) -> bool {
    bytes.len() >= 8
        && bytes[0] == 0xD0
        && bytes[1] == 0xCF
        && bytes[2] == 0x11
        && bytes[3] == 0xE0
        && bytes[4] == 0xA1
        && bytes[5] == 0xB1
        && bytes[6] == 0x1A
        && bytes[7] == 0xE1
}

/// Normalizes a ZIP internal path, returning `None` if it attempts path traversal (`..`).
pub fn normalize_zip_path(raw: &str) -> Option<String> {
    let cleaned = raw.replace('\\', "/");
    let stripped = cleaned.trim_start_matches('/');
    for seg in stripped.split('/') {
        if seg == ".." {
            return None;
        }
    }
    Some(stripped.to_string())
}

/// Resolves a relative OOXML/EPUB `target` against `base_entry_path`.
pub fn resolve_relative_path(base_entry_path: &str, target: &str) -> Option<String> {
    let stripped = target.split('#').next()?.split('?').next()?.trim();
    if stripped.is_empty() {
        return None;
    }
    let decoded = percent_decode(stripped).replace('\\', "/");
    if decoded.starts_with('/') {
        return normalize_zip_path(&decoded);
    }

    let base_norm = base_entry_path.replace('\\', "/");
    let mut base_segments: Vec<&str> = match base_norm.rfind('/') {
        Some(idx) => base_norm[..idx]
            .split('/')
            .filter(|s| !s.is_empty())
            .collect(),
        None => Vec::new(),
    };

    for seg in decoded.split('/') {
        if seg.is_empty() || seg == "." {
            continue;
        }
        if seg == ".." {
            if base_segments.is_empty() {
                return None;
            }
            base_segments.pop();
        } else {
            base_segments.push(seg);
        }
    }
    Some(base_segments.join("/"))
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (hex_val(bytes[i + 1]), hex_val(bytes[i + 2])) {
                out.push((h << 4) | l);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_val(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

/// Core OOXML metadata parsed from `docProps/core.xml`.
#[derive(Debug, Default, Clone)]
pub struct CoreProperties {
    pub title: Option<String>,
    pub author: Option<String>,
    pub subject: Option<String>,
    pub keywords: Option<String>,
}

/// Relationship target parsed from an OOXML `.rels` XML file.
#[derive(Debug, Clone)]
pub struct OoxmlRel {
    pub target: String,
    pub rel_type: String,
}

/// Extracts local name of an XML tag or attribute (`w:p` -> `p`).
#[inline]
pub fn xml_local_name(raw: &[u8]) -> &[u8] {
    match raw.iter().rposition(|&b| b == b':') {
        Some(idx) => &raw[idx + 1..],
        None => raw,
    }
}

/// Streaming zero-DOM parser for `docProps/core.xml`.
pub fn parse_core_properties(xml_text: Option<&str>) -> CoreProperties {
    let Some(xml) = xml_text else {
        return CoreProperties::default();
    };
    if xml.trim().is_empty() {
        return CoreProperties::default();
    }
    let mut reader = Reader::from_str(xml);
    let mut props = CoreProperties::default();
    let mut current_field: Option<&'static str> = None;
    let mut buf = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let local = xml_local_name(e.name().into_inner());
                current_field = match local {
                    b"title" => Some("title"),
                    b"creator" => Some("creator"),
                    b"subject" => Some("subject"),
                    b"keywords" => Some("keywords"),
                    _ => None,
                };
                buf.clear();
            }
            Ok(Event::Text(e)) => {
                if current_field.is_some() {
                    if let Ok(t) = e.decode() {
                        buf.push_str(&t);
                    }
                }
            }
            Ok(Event::GeneralRef(e)) => {
                if current_field.is_some() {
                    if let Some(ch) = decode_xml_entity(e.as_ref()) {
                        buf.push_str(&ch);
                    }
                }
            }
            Ok(Event::End(_)) => {
                if let Some(field) = current_field.take() {
                    let trimmed = buf.trim().to_string();
                    if !trimmed.is_empty() {
                        match field {
                            "title" => props.title = Some(trimmed),
                            "creator" => props.author = Some(trimmed),
                            "subject" => props.subject = Some(trimmed),
                            "keywords" => props.keywords = Some(trimmed),
                            _ => {}
                        }
                    }
                    buf.clear();
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    props
}

/// Streaming zero-DOM parser for OOXML `.rels` files.
pub fn parse_relationships(rels_xml: Option<&str>) -> HashMap<String, OoxmlRel> {
    let mut map = HashMap::new();
    let Some(xml) = rels_xml else {
        return map;
    };
    if xml.trim().is_empty() {
        return map;
    }
    let mut reader = Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(Event::Empty(e)) | Ok(Event::Start(e)) => {
                if xml_local_name(e.name().into_inner()) == b"Relationship" {
                    let mut id = None;
                    let mut target = None;
                    let mut rel_type = String::new();
                    for attr in e.attributes().flatten() {
                        let key = xml_local_name(attr.key.as_ref());
                        let val = attr
                            .decoded_and_normalized_value(XmlVersion::Implicit1_0, reader.decoder())
                            .unwrap_or_default()
                            .into_owned();
                        match key {
                            b"Id" => id = Some(val),
                            b"Target" => target = Some(val),
                            b"Type" => rel_type = val,
                            _ => {}
                        }
                    }
                    if let (Some(id), Some(target)) = (id, target) {
                        if !id.is_empty() && !target.is_empty() {
                            map.insert(id, OoxmlRel { target, rel_type });
                        }
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    map
}

/// Decodes standard XML/HTML character references (`amp`, `lt`, `gt`, `quot`, `apos`, `#...`, `#x...`,
/// plus common HTML entities like `nbsp`, `zwnj`, `zwj`, `mdash`, etc.).
pub fn decode_xml_entity(raw: &[u8]) -> Option<String> {
    let name = std::str::from_utf8(raw).ok()?;
    if let Some(hex) = name.strip_prefix("#x").or_else(|| name.strip_prefix("#X")) {
        let cp = u32::from_str_radix(hex, 16).ok()?;
        return char::from_u32(cp).map(|c| c.to_string());
    }
    if let Some(dec) = name.strip_prefix('#') {
        let cp = dec.parse::<u32>().ok()?;
        return char::from_u32(cp).map(|c| c.to_string());
    }
    let mapped = match name {
        "amp" => "&",
        "lt" => "<",
        "gt" => ">",
        "quot" => "\"",
        "apos" => "'",
        "nbsp" => " ",
        "mdash" => "\u{2014}",
        "ndash" => "\u{2013}",
        "rsquo" => "\u{2019}",
        "lsquo" => "\u{2018}",
        "rdquo" => "\u{201D}",
        "ldquo" => "\u{201C}",
        "hellip" => "\u{2026}",
        "copy" => "\u{00A9}",
        "reg" => "\u{00AE}",
        "trade" => "\u{2122}",
        "times" => "\u{00D7}",
        "sect" => "\u{00A7}",
        "laquo" => "\u{00AB}",
        "raquo" => "\u{00BB}",
        "bull" => "\u{2022}",
        "middot" => "\u{00B7}",
        "deg" => "\u{00B0}",
        "plusmn" => "\u{00B1}",
        "euro" => "\u{20AC}",
        "pound" => "\u{00A3}",
        "yen" => "\u{00A5}",
        "zwnj" => "\u{200C}",
        "zwj" => "\u{200D}",
        _ => return None,
    };
    Some(mapped.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use zip::write::SimpleFileOptions;
    use zip::ZipWriter;

    #[test]
    fn rejects_ole2_path_traversal_encrypted_and_zip_bomb() {
        let ole2 = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0x00];
        assert!(SafeZipArchive::open_bytes(&ole2, "docx", "DOCX", 0, None, None).is_err());

        // Path traversal archive
        let mut cursor = Cursor::new(Vec::new());
        {
            let mut zw = ZipWriter::new(&mut cursor);
            zw.start_file("../evil.xml", SimpleFileOptions::default())
                .unwrap();
            zw.write_all(b"<bad/>").unwrap();
            zw.finish().unwrap();
        }
        let err = SafeZipArchive::open_bytes(cursor.get_ref(), "docx", "DOCX", 0, None, None);
        assert!(err.is_err());

        // Encrypted OOXML archive
        let mut cursor2 = Cursor::new(Vec::new());
        {
            let mut zw = ZipWriter::new(&mut cursor2);
            zw.start_file("EncryptionInfo", SimpleFileOptions::default())
                .unwrap();
            zw.write_all(b"enc").unwrap();
            zw.finish().unwrap();
        }
        assert!(
            SafeZipArchive::open_bytes(cursor2.get_ref(), "docx", "DOCX", 0, None, None).is_err()
        );

        // Zip bomb: 3 MB of zeros compressed to ~3 KB (> 150x ratio)
        let mut bomb = Cursor::new(Vec::new());
        {
            let mut zw = ZipWriter::new(&mut bomb);
            let opts =
                SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
            zw.start_file("word/document.xml", opts).unwrap();
            zw.write_all(&vec![b'A'; 3 * 1024 * 1024]).unwrap();
            zw.finish().unwrap();
        }
        let mut safe = SafeZipArchive::open_bytes(bomb.get_ref(), "docx", "DOCX", 0, None, None)
            .expect("header opens");
        assert!(safe.read_bytes("word/document.xml").is_err());
    }

    #[test]
    fn rejects_inconsistent_local_header_and_symlinks() {
        // Build a valid archive and mutate the local file header filename to create a
        // Local File Header vs Central Directory mismatch (RUSTSEC-2026-0548).
        let mut cursor = Cursor::new(Vec::new());
        {
            let mut zw = ZipWriter::new(&mut cursor);
            zw.start_file("word/document.xml", SimpleFileOptions::default())
                .unwrap();
            zw.write_all(b"<doc/>").unwrap();
            zw.finish().unwrap();
        }
        let mut tampered = cursor.into_inner();
        let needle = b"word/document.xml";
        let first_pos = tampered
            .windows(needle.len())
            .position(|w| w == needle)
            .expect("local header filename");
        tampered[first_pos] = b'x';

        let err = SafeZipArchive::open_bytes(&tampered, "docx", "DOCX", 0, None, None);
        assert!(
            err.is_err(),
            "Archive with LFH/CDFH filename mismatch must be rejected"
        );

        // Symlink entry inside untrusted document archive must be rejected.
        let mut symlink_zip = Cursor::new(Vec::new());
        {
            let mut zw = ZipWriter::new(&mut symlink_zip);
            zw.add_symlink("word/link.xml", "/etc/passwd", SimpleFileOptions::default())
                .unwrap();
            zw.finish().unwrap();
        }
        let err_sym =
            SafeZipArchive::open_bytes(symlink_zip.get_ref(), "docx", "DOCX", 0, None, None);
        assert!(
            err_sym.is_err(),
            "Archive containing Unix symlink entry must be rejected"
        );
    }
}
