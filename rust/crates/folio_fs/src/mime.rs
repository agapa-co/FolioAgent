use std::fs::File;
use std::io::Read;
use std::path::Path;

/// Fast extension-first MIME type detector with single-read magic-byte fallback via `infer`.
///
/// Mirrors `DesktopFileSystemAdapter._mimeResolver` in Dart so discovered documents receive
/// identical MIME classifications.
pub fn detect_mime_type(path: &Path) -> String {
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        if let Some(mime) = lookup_by_extension(ext) {
            return mime.to_string();
        }
    }

    // Fallback: sniff up to 64 header bytes for extensionless or unrecognized files.
    if let Ok(mut file) = File::open(path) {
        let mut buf = [0u8; 64];
        if let Ok(n) = file.read(&mut buf) {
            if n > 0 {
                let header = &buf[..n];
                if let Some(kind) = infer::get(header) {
                    return kind.mime_type().to_string();
                }
                if header.starts_with(b"%PDF-") {
                    return "application/pdf".to_string();
                }
            }
        }
    }

    "application/octet-stream".to_string()
}

pub fn lookup_by_extension(ext: &str) -> Option<&'static str> {
    match ext.to_ascii_lowercase().as_str() {
        // Documents & office formats
        "pdf" => Some("application/pdf"),
        "docx" => Some("application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
        "doc" => Some("application/msword"),
        "xlsx" => Some("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"),
        "xlsm" => Some("application/vnd.ms-excel.sheet.macroenabled.12"),
        "xls" => Some("application/vnd.ms-excel"),
        "pptx" => Some("application/vnd.openxmlformats-officedocument.presentationml.presentation"),
        "ppt" => Some("application/vnd.ms-powerpoint"),
        "epub" => Some("application/epub+zip"),
        "rtf" => Some("application/rtf"),
        "odt" => Some("application/vnd.oasis.opendocument.text"),
        "ods" => Some("application/vnd.oasis.opendocument.spreadsheet"),
        "odp" => Some("application/vnd.oasis.opendocument.presentation"),

        // Text, markup & structured data
        "txt" | "log" | "text" | "ini" | "cfg" | "conf" | "env" => Some("text/plain"),
        "md" | "markdown" | "mdown" | "mkd" => Some("text/markdown"),
        "csv" => Some("text/csv"),
        "tsv" => Some("text/tab-separated-values"),
        "json" | "jsonc" | "jsonl" => Some("application/json"),
        "xml" | "xaml" | "csproj" | "fsproj" | "vbproj" | "props" | "targets" => {
            Some("application/xml")
        }
        "html" | "htm" | "xhtml" => Some("text/html"),
        "mhtml" | "mht" => Some("multipart/related"),
        "eml" => Some("message/rfc822"),
        "mbox" => Some("application/mbox"),
        "mp3" => Some("audio/mpeg"),
        "wav" => Some("audio/wav"),
        "m4a" => Some("audio/mp4"),
        "ogg" => Some("audio/ogg"),
        "flac" => Some("audio/flac"),
        "css" => Some("text/css"),
        "scss" | "sass" | "less" => Some("text/x-scss"),
        "yaml" | "yml" => Some("text/yaml"),
        "toml" => Some("application/toml"),

        // Source code (C#/.NET, systems, mobile, web, scripting, query, infra)
        "cs" | "csx" => Some("text/x-csharp"),
        "razor" | "cshtml" => Some("text/x-razor"),
        "fs" | "fsx" | "fsi" => Some("text/x-fsharp"),
        "vb" => Some("text/x-vb"),
        "sln" => Some("text/plain"),
        "dart" => Some("text/x-dart"),
        "rs" => Some("text/x-rust"),
        "py" | "pyi" => Some("text/x-python"),
        "ts" | "tsx" | "mts" | "cts" => Some("text/typescript"),
        "js" | "jsx" | "mjs" | "cjs" => Some("text/javascript"),
        "go" => Some("text/x-go"),
        "java" => Some("text/x-java-source"),
        "kt" | "kts" => Some("text/x-kotlin"),
        "swift" => Some("text/x-swift"),
        "c" | "h" => Some("text/x-c"),
        "cpp" | "cc" | "cxx" | "hpp" | "hh" | "hxx" => Some("text/x-c++"),
        "m" | "mm" => Some("text/x-objective-c"),
        "rb" => Some("text/x-ruby"),
        "php" => Some("text/x-php"),
        "scala" => Some("text/x-scala"),
        "groovy" | "gradle" => Some("text/x-groovy"),
        "lua" => Some("text/x-lua"),
        "r" => Some("text/x-r"),
        "zig" => Some("text/x-zig"),
        "ex" | "exs" => Some("text/x-elixir"),
        "erl" => Some("text/x-erlang"),
        "clj" | "cljs" | "cljc" => Some("text/x-clojure"),
        "hs" => Some("text/x-haskell"),
        "pl" | "pm" => Some("text/x-perl"),
        "vue" | "svelte" => Some("text/plain"),
        "sh" | "bash" | "zsh" | "fish" => Some("text/x-shellscript"),
        "ps1" | "psm1" | "psd1" => Some("text/x-powershell"),
        "bat" | "cmd" => Some("text/x-batch"),
        "sql" => Some("application/sql"),
        "graphql" | "gql" => Some("application/graphql"),
        "proto" => Some("text/x-protobuf"),
        "cmake" | "dockerfile" | "tf" | "hcl" | "nix" | "asm" | "s" => Some("text/plain"),

        // Images (OCR-eligible & embedded)
        "png" => Some("image/png"),
        "jpg" | "jpeg" => Some("image/jpeg"),
        "gif" => Some("image/gif"),
        "webp" => Some("image/webp"),
        "bmp" => Some("image/bmp"),
        "tif" | "tiff" => Some("image/tiff"),
        "svg" => Some("image/svg+xml"),
        "ico" => Some("image/x-icon"),
        "avif" => Some("image/avif"),
        "heic" => Some("image/heic"),

        // Archives & model binaries
        "zip" => Some("application/zip"),
        "gz" | "gzip" => Some("application/gzip"),
        "tar" => Some("application/x-tar"),
        "7z" => Some("application/x-7z-compressed"),
        "gguf" | "onnx" | "litertlm" | "traineddata" => Some("application/octet-stream"),

        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn extension_and_magic_header_detection() {
        assert_eq!(lookup_by_extension("MD"), Some("text/markdown"));
        assert_eq!(lookup_by_extension("csv"), Some("text/csv"));
        assert_eq!(
            lookup_by_extension("xlsx"),
            Some("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        );
        assert_eq!(lookup_by_extension("epub"), Some("application/epub+zip"));

        let tmp = std::env::temp_dir().join("folio_mime_magic_pdf_test");
        {
            let mut f = File::create(&tmp).expect("create temp");
            f.write_all(b"%PDF-1.7\n%binary").expect("write pdf");
        }
        assert_eq!(detect_mime_type(&tmp), "application/pdf");
        let _ = std::fs::remove_file(&tmp);
    }
}
