use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

/// Structural role of an extracted block (mirrors Dart `ExtractedBlockType`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ExtractedBlockType {
    Heading,
    Paragraph,
    ListItem,
    CodeBlock,
    TableRow,
    Quote,
}

/// Structural block emitted by format parsers with exact **UTF-16** character offsets.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ExtractedBlock {
    pub block_type: ExtractedBlockType,
    pub text: String,
    pub start_offset: usize,
    pub end_offset: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub page_number: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub heading: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub heading_level: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub line_start: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub line_end: Option<i32>,
    #[serde(default)]
    pub location_metadata: Map<String, Value>,
}

/// Parsed document output consumed by [`crate::StructureAwareChunker`].
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExtractedDocument {
    pub raw_text: String,
    pub format: String,
    pub encoding: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(default)]
    pub metadata: Map<String, Value>,
    pub blocks: Vec<ExtractedBlock>,
}

/// Persisted chunk DTO mirroring Dart `DocumentChunk` with exact UTF-16 offsets and JSON metadata.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct DocumentChunkDto {
    pub id: String,
    pub document_id: String,
    pub chunk_index: usize,
    pub extracted_text: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub page_number: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub heading: Option<String>,
    pub start_offset: usize,
    pub end_offset: usize,
    pub location_metadata: String,
}
