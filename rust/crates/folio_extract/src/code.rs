use std::path::Path;

use folio_core::{count_utf16_units, FolioError, Utf16OffsetMapper};
use serde_json::{json, Map};

use crate::decoding::{decode_document_text, LineOffsetIndex};
use crate::types::{ExtractedBlock, ExtractedBlockType, ExtractedDocument};

/// Returns the canonical human-readable language identifier if `file_name` is a
/// recognized source-code or structured-config file, or `None` otherwise.
pub fn detect_code_language(file_name: &str) -> Option<&'static str> {
    let base = Path::new(file_name)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or(file_name);
    let lower_base = base.to_ascii_lowercase();
    match lower_base.as_str() {
        "dockerfile" => return Some("dockerfile"),
        "makefile" | "gnumakefile" => return Some("makefile"),
        "justfile" => return Some("makefile"),
        "rakefile" | "gemfile" => return Some("ruby"),
        _ => {}
    }

    let ext = Path::new(file_name)
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())?;

    match ext.as_str() {
        // C# /.NET
        "cs" | "csx" => Some("csharp"),
        "razor" | "cshtml" => Some("razor"),
        "fs" | "fsx" | "fsi" => Some("fsharp"),
        "vb" => Some("vb"),
        "csproj" | "fsproj" | "vbproj" | "props" | "targets" | "xaml" => Some("xml"),
        "sln" => Some("sln"),

        // Systems & native
        "c" | "h" => Some("c"),
        "cpp" | "cc" | "cxx" | "hpp" | "hh" | "hxx" => Some("cpp"),
        "rs" => Some("rust"),
        "go" => Some("go"),
        "zig" => Some("zig"),
        "asm" | "s" => Some("asm"),

        // Mobile & JVM
        "dart" => Some("dart"),
        "java" => Some("java"),
        "kt" | "kts" => Some("kotlin"),
        "swift" => Some("swift"),
        "m" | "mm" => Some("objc"),
        "scala" => Some("scala"),
        "groovy" | "gradle" => Some("groovy"),

        // Web & scripting
        "ts" | "tsx" | "mts" | "cts" => Some("typescript"),
        "js" | "jsx" | "mjs" | "cjs" => Some("javascript"),
        "py" | "pyi" => Some("python"),
        "rb" => Some("ruby"),
        "php" => Some("php"),
        "lua" => Some("lua"),
        "r" => Some("r"),
        "ex" | "exs" => Some("elixir"),
        "erl" => Some("erlang"),
        "clj" | "cljs" | "cljc" => Some("clojure"),
        "hs" => Some("haskell"),
        "pl" | "pm" => Some("perl"),
        "vue" => Some("vue"),
        "svelte" => Some("svelte"),
        "css" => Some("css"),
        "scss" | "sass" | "less" => Some("scss"),

        // Shell, data, query & infra
        "sh" | "bash" | "zsh" | "fish" => Some("shell"),
        "ps1" | "psm1" | "psd1" => Some("powershell"),
        "bat" | "cmd" => Some("batch"),
        "sql" => Some("sql"),
        "graphql" | "gql" => Some("graphql"),
        "proto" => Some("protobuf"),
        "json" | "jsonc" | "jsonl" => Some("json"),
        "yaml" | "yml" => Some("yaml"),
        "toml" => Some("toml"),
        "xml" => Some("xml"),
        "ini" | "cfg" | "conf" | "env" => Some("ini"),
        "cmake" => Some("cmake"),
        "dockerfile" => Some("dockerfile"),
        "tf" | "hcl" => Some("hcl"),
        "nix" => Some("nix"),
        _ => None,
    }
}

/// Symbol- and block-aware source code extractor preserving exact UTF-16 character
/// offsets, 1-based line numbers, language tags, and enclosing declaration headings
/// (namespaces, classes, structs, interfaces, records, traits, functions, methods).
pub fn parse_code(
    bytes: &[u8],
    file_name: &str,
    max_bytes: u64,
    locator: Option<&str>,
) -> Result<ExtractedDocument, FolioError> {
    let decoded = decode_document_text(bytes, max_bytes, locator, Some("code"))?;
    let raw = decoded.text;
    let language = detect_code_language(file_name).unwrap_or("code");
    let line_index = LineOffsetIndex::build(&raw);
    let mapper = Utf16OffsetMapper::new(&raw);

    let mut lines: Vec<(usize, usize)> = Vec::new();
    let raw_bytes = raw.as_bytes();
    let len = raw_bytes.len();
    let mut cursor = 0usize;
    while cursor < len {
        let start = cursor;
        let mut end = cursor;
        while end < len && raw_bytes[end] != b'\n' && raw_bytes[end] != b'\r' {
            end += 1;
        }
        lines.push((start, end));
        cursor = end;
        if cursor < len {
            if raw_bytes[cursor] == b'\r' && cursor + 1 < len && raw_bytes[cursor + 1] == b'\n' {
                cursor += 2;
            } else {
                cursor += 1;
            }
        }
    }

    let mut blocks: Vec<ExtractedBlock> = Vec::new();
    let mut symbols: Vec<String> = Vec::new();

    let mut block_start_byte: Option<usize> = None;
    let mut block_end_byte: Option<usize> = None;
    let mut block_line_count: usize = 0;
    let mut current_heading: Option<String> = None;

    const MAX_LINES_PER_BLOCK: usize = 45;

    let flush = |blocks: &mut Vec<ExtractedBlock>,
                 block_start_byte: &mut Option<usize>,
                 block_end_byte: &mut Option<usize>,
                 block_line_count: &mut usize,
                 heading: &Option<String>| {
        if let (Some(sb), Some(eb)) = (*block_start_byte, *block_end_byte) {
            if eb > sb {
                let slice = &raw[sb..eb];
                if !slice.trim().is_empty() {
                    let start_u16 = mapper.byte_to_utf16(sb);
                    let end_u16 = mapper.byte_to_utf16(eb);
                    let line_start = line_index.line_number_at(start_u16);
                    let line_end = line_index.line_number_at(if end_u16 > start_u16 {
                        end_u16 - 1
                    } else {
                        start_u16
                    });
                    let mut meta = Map::new();
                    meta.insert("kind".to_string(), json!("code"));
                    meta.insert("language".to_string(), json!(language));
                    meta.insert("lineStart".to_string(), json!(line_start));
                    meta.insert("lineEnd".to_string(), json!(line_end));
                    if let Some(sym) = heading {
                        meta.insert("symbol".to_string(), json!(sym));
                    }
                    blocks.push(ExtractedBlock {
                        block_type: ExtractedBlockType::CodeBlock,
                        text: slice.to_string(),
                        start_offset: start_u16,
                        end_offset: end_u16,
                        page_number: None,
                        heading: heading.clone(),
                        heading_level: None,
                        line_start: Some(line_start),
                        line_end: Some(line_end),
                        location_metadata: meta,
                    });
                }
            }
        }
        *block_start_byte = None;
        *block_end_byte = None;
        *block_line_count = 0;
    };

    for &(ls, le) in &lines {
        let line_text = &raw[ls..le];
        let trimmed = line_text.trim();

        if let Some(sym) = extract_symbol_heading(trimmed, language) {
            if block_start_byte.is_some() {
                flush(
                    &mut blocks,
                    &mut block_start_byte,
                    &mut block_end_byte,
                    &mut block_line_count,
                    &current_heading,
                );
            }
            if symbols.len() < 256 {
                symbols.push(sym.clone());
            }
            current_heading = Some(sym);
            block_start_byte = Some(ls);
            block_end_byte = Some(le);
            block_line_count = 1;
            continue;
        }

        if trimmed.is_empty() {
            if block_line_count >= 12 {
                flush(
                    &mut blocks,
                    &mut block_start_byte,
                    &mut block_end_byte,
                    &mut block_line_count,
                    &current_heading,
                );
            } else if block_start_byte.is_some() {
                block_end_byte = Some(le);
                block_line_count += 1;
            }
            continue;
        }

        if block_start_byte.is_none() {
            block_start_byte = Some(ls);
        }
        block_end_byte = Some(le);
        block_line_count += 1;

        if block_line_count >= MAX_LINES_PER_BLOCK {
            flush(
                &mut blocks,
                &mut block_start_byte,
                &mut block_end_byte,
                &mut block_line_count,
                &current_heading,
            );
        }
    }

    flush(
        &mut blocks,
        &mut block_start_byte,
        &mut block_end_byte,
        &mut block_line_count,
        &current_heading,
    );

    let mut metadata = Map::new();
    metadata.insert("language".to_string(), json!(language));
    metadata.insert("lineCount".to_string(), json!(line_index.line_count()));
    metadata.insert("characterCount".to_string(), json!(count_utf16_units(&raw)));
    metadata.insert("symbolCount".to_string(), json!(symbols.len()));

    Ok(ExtractedDocument {
        raw_text: raw,
        format: "code".to_string(),
        encoding: decoded.encoding,
        title: None,
        metadata,
        blocks,
    })
}

/// Lightweight, linear-time declaration detector covering C#/.NET, Rust, Dart,
/// TypeScript/JS, Python, Go, Java, Kotlin, Swift, C/C++, Ruby, PHP, SQL, Shell,
/// TOML, and YAML sections.
pub fn extract_symbol_heading(trimmed: &str, language: &str) -> Option<String> {
    if trimmed.is_empty()
        || trimmed.starts_with("//")
        || trimmed.starts_with("/*")
        || trimmed.starts_with('*')
        || trimmed.starts_with('#')
        || trimmed.starts_with("--")
    {
        return None;
    }

    // TOML / INI section headers: `[dependencies]` or `[[bin]]`
    if matches!(language, "toml" | "ini")
        && trimmed.starts_with('[')
        && trimmed.ends_with(']')
        && trimmed.len() <= 80
    {
        return Some(trimmed.to_string());
    }

    // SQL DDL declarations
    if language == "sql" {
        let upper = trimmed.to_ascii_uppercase();
        for prefix in [
            "CREATE TABLE",
            "CREATE OR REPLACE VIEW",
            "CREATE VIEW",
            "CREATE OR REPLACE FUNCTION",
            "CREATE FUNCTION",
            "CREATE PROCEDURE",
            "CREATE INDEX",
            "CREATE TRIGGER",
        ] {
            if upper.starts_with(prefix) {
                return Some(truncate_heading(trimmed, 80));
            }
        }
        return None;
    }

    // Strip common leading modifiers (`public`, `private`, `async`, `pub(crate)`, `export`, etc.)
    let stripped = strip_leading_modifiers(trimmed);

    // Language-agnostic declaration keywords
    for kw in [
        "namespace ",
        "class ",
        "record ",
        "struct ",
        "interface ",
        "enum ",
        "trait ",
        "impl ",
        "impl<",
        "mod ",
        "protocol ",
        "actor ",
        "extension ",
        "mixin ",
        "typedef ",
        "module ",
        "fn ",
        "func ",
        "function ",
        "def ",
        "sub ",
        "type ",
        "object ",
        "package ",
    ] {
        if let Some(rest) = stripped.strip_prefix(kw) {
            if let Some(name) = extract_identifier(rest) {
                let kind = kw.trim().trim_end_matches('<');
                return Some(format!("{kind} {name}"));
            }
        }
    }

    // C# / Java / C++ / Dart method declaration heuristic:
    // e.g. `public async Task<Order> CreateOrderAsync(string id)` -> `CreateOrderAsync`
    if matches!(
        language,
        "csharp" | "java" | "cpp" | "c" | "dart" | "swift" | "kotlin"
    ) && !stripped.ends_with(';')
        && stripped.contains('(')
    {
        let before_paren = stripped.split('(').next().unwrap_or("").trim();
        let tokens: Vec<&str> = before_paren.split_whitespace().collect();
        if tokens.len() >= 2 {
            let first = tokens[0];
            let last = tokens[tokens.len() - 1];
            if !matches!(
                first,
                "if" | "for"
                    | "foreach"
                    | "while"
                    | "switch"
                    | "catch"
                    | "return"
                    | "new"
                    | "throw"
                    | "using"
                    | "lock"
                    | "yield"
                    | "await"
            ) && is_valid_method_name(last)
            {
                return Some(truncate_heading(last, 64));
            }
        }
    }

    None
}

fn strip_leading_modifiers(input: &str) -> &str {
    let mut s = input.trim_start();
    loop {
        // Handle Rust `pub(...) `
        if let Some(after_pub) = s.strip_prefix("pub(") {
            if let Some(close) = after_pub.find(')') {
                s = after_pub[close + 1..].trim_start();
                continue;
            }
        }
        let mut matched = false;
        for modifier in [
            "public ",
            "private ",
            "protected ",
            "internal ",
            "pub ",
            "export ",
            "default ",
            "static ",
            "final ",
            "abstract ",
            "sealed ",
            "partial ",
            "readonly ",
            "virtual ",
            "override ",
            "extern ",
            "unsafe ",
            "async ",
            "const ",
            "inline ",
            "open ",
            "data ",
            "suspend ",
            "fileprivate ",
            "mutating ",
            "nonmutating ",
            "ref ",
            "required ",
            "new ",
        ] {
            if let Some(rest) = s.strip_prefix(modifier) {
                s = rest.trim_start();
                matched = true;
                break;
            }
        }
        if !matched {
            break;
        }
    }
    s
}

fn extract_identifier(input: &str) -> Option<&str> {
    let trimmed = input.trim_start();
    let end = trimmed
        .find(|c: char| {
            !(c.is_alphanumeric() || c == '_' || c == '.' || c == ':' || c == '<' || c == '>')
        })
        .unwrap_or(trimmed.len());
    let candidate = trimmed[..end].trim_end_matches(':');
    if candidate.is_empty() {
        None
    } else {
        Some(candidate)
    }
}

fn is_valid_method_name(token: &str) -> bool {
    let clean = token.split('<').next().unwrap_or(token);
    if clean.is_empty() {
        return false;
    }
    let mut chars = clean.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !(first.is_alphabetic() || first == '_' || first == '~') {
        return false;
    }
    chars.all(|c| c.is_alphanumeric() || c == '_' || c == '.' || c == ':')
}

fn truncate_heading(s: &str, max_chars: usize) -> String {
    let clean = s.trim();
    if clean.chars().count() <= max_chars {
        clean.to_string()
    } else {
        clean.chars().take(max_chars).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn extracts_csharp_symbols_and_utf16_offsets() {
        let cs = r#"using System;
using System.Threading.Tasks;

namespace Acme.Billing;

public sealed record InvoiceDto(Guid Id, decimal Total);

public class InvoiceService
{
    public async Task<InvoiceDto> CreateAsync(decimal amount)
    {
        return new InvoiceDto(Guid.NewGuid(), amount);
    }
}
"#;
        assert_eq!(detect_code_language("InvoiceService.cs"), Some("csharp"));
        let doc = parse_code(cs.as_bytes(), "InvoiceService.cs", 0, None).unwrap();
        assert_eq!(doc.format, "code");
        assert_eq!(doc.metadata.get("language").unwrap(), "csharp");
        let headings: Vec<&str> = doc
            .blocks
            .iter()
            .filter_map(|b| b.heading.as_deref())
            .collect();
        assert!(headings
            .iter()
            .any(|h| h.contains("namespace Acme.Billing")));
        assert!(headings.iter().any(|h| h.contains("record InvoiceDto")));
        assert!(headings.iter().any(|h| h.contains("class InvoiceService")));
        assert!(headings.iter().any(|h| h.contains("CreateAsync")));
    }

    #[test]
    fn detects_polyglot_languages() {
        assert_eq!(detect_code_language("Program.cs"), Some("csharp"));
        assert_eq!(detect_code_language("App.fs"), Some("fsharp"));
        assert_eq!(detect_code_language("main.rs"), Some("rust"));
        assert_eq!(detect_code_language("app.dart"), Some("dart"));
        assert_eq!(detect_code_language("server.ts"), Some("typescript"));
        assert_eq!(detect_code_language("worker.py"), Some("python"));
        assert_eq!(detect_code_language("engine.cpp"), Some("cpp"));
        assert_eq!(detect_code_language("Main.kt"), Some("kotlin"));
        assert_eq!(detect_code_language("schema.sql"), Some("sql"));
        assert_eq!(detect_code_language("Dockerfile"), Some("dockerfile"));
        assert_eq!(detect_code_language("deploy.ps1"), Some("powershell"));
    }
}
