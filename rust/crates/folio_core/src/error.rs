use std::cell::RefCell;

use serde::{Deserialize, Serialize};
use thiserror::Error;

/// Stable numeric status codes returned across the `folio_rust_*` C ABI.
#[repr(i32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum FolioErrorCode {
    Ok = 0,
    InvalidArgument = 1,
    Cancelled = 2,
    StorageAccess = 3,
    DocumentParse = 4,
    Ocr = 5,
    ModelCompatibility = 6,
    InsufficientMemory = 7,
    PowerConstraint = 8,
    ZipBombOrSecurity = 9,
    InternalPanic = 99,
    Unknown = 100,
}

impl FolioErrorCode {
    pub const fn as_i32(self) -> i32 {
        self as i32
    }
}

/// Structured domain error produced by FolioAgent Rust engine crates.
///
/// Maps 1:1 to Dart exceptions in `lib/domain/errors.dart`.
#[derive(Debug, Error)]
pub enum FolioError {
    #[error("Invalid argument: {message}")]
    InvalidArgument { message: String },

    #[error("Operation cancelled")]
    Cancelled,

    #[error("{message}")]
    StorageAccess {
        message: String,
        locator: Option<String>,
    },

    #[error("{message}")]
    DocumentParse {
        message: String,
        locator: Option<String>,
        format: Option<String>,
    },

    #[error("{message}")]
    Ocr { message: String },

    #[error("{message}")]
    ModelCompatibility {
        message: String,
        model_id: Option<String>,
        architecture: Option<String>,
    },

    #[error("{message}")]
    InsufficientMemory {
        message: String,
        required_bytes: Option<u64>,
        available_bytes: Option<u64>,
    },

    #[error("{message}")]
    PowerConstraint {
        message: String,
        operation_name: String,
    },

    #[error("{message}")]
    ZipBombOrSecurity {
        message: String,
        locator: Option<String>,
        format: Option<String>,
    },

    #[error("Internal Rust engine panic: {message}")]
    InternalPanic { message: String },
}

impl FolioError {
    pub fn code(&self) -> FolioErrorCode {
        match self {
            Self::InvalidArgument { .. } => FolioErrorCode::InvalidArgument,
            Self::Cancelled => FolioErrorCode::Cancelled,
            Self::StorageAccess { .. } => FolioErrorCode::StorageAccess,
            Self::DocumentParse { .. } => FolioErrorCode::DocumentParse,
            Self::Ocr { .. } => FolioErrorCode::Ocr,
            Self::ModelCompatibility { .. } => FolioErrorCode::ModelCompatibility,
            Self::InsufficientMemory { .. } => FolioErrorCode::InsufficientMemory,
            Self::PowerConstraint { .. } => FolioErrorCode::PowerConstraint,
            Self::ZipBombOrSecurity { .. } => FolioErrorCode::ZipBombOrSecurity,
            Self::InternalPanic { .. } => FolioErrorCode::InternalPanic,
        }
    }

    pub fn invalid_arg(message: impl Into<String>) -> Self {
        Self::InvalidArgument {
            message: message.into(),
        }
    }

    pub fn storage(message: impl Into<String>, locator: Option<String>) -> Self {
        Self::StorageAccess {
            message: message.into(),
            locator,
        }
    }

    pub fn parse(
        message: impl Into<String>,
        locator: Option<String>,
        format: Option<String>,
    ) -> Self {
        Self::DocumentParse {
            message: message.into(),
            locator,
            format,
        }
    }

    pub fn security(
        message: impl Into<String>,
        locator: Option<String>,
        format: Option<String>,
    ) -> Self {
        Self::ZipBombOrSecurity {
            message: message.into(),
            locator,
            format,
        }
    }

    pub fn to_payload(&self) -> ErrorPayload {
        match self {
            Self::InvalidArgument { message } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "invalid_argument".to_string(),
                message: message.clone(),
                locator: None,
                format: None,
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
            Self::Cancelled => ErrorPayload {
                code: self.code().as_i32(),
                kind: "cancelled".to_string(),
                message: self.to_string(),
                locator: None,
                format: None,
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
            Self::StorageAccess { message, locator } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "storage_access".to_string(),
                message: message.clone(),
                locator: locator.clone(),
                format: None,
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
            Self::DocumentParse {
                message,
                locator,
                format,
            } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "document_parse".to_string(),
                message: message.clone(),
                locator: locator.clone(),
                format: format.clone(),
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
            Self::Ocr { message } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "ocr".to_string(),
                message: message.clone(),
                locator: None,
                format: None,
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
            Self::ModelCompatibility {
                message,
                model_id,
                architecture,
            } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "model_compatibility".to_string(),
                message: message.clone(),
                locator: None,
                format: None,
                model_id: model_id.clone(),
                architecture: architecture.clone(),
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
            Self::InsufficientMemory {
                message,
                required_bytes,
                available_bytes,
            } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "insufficient_memory".to_string(),
                message: message.clone(),
                locator: None,
                format: None,
                model_id: None,
                architecture: None,
                required_bytes: *required_bytes,
                available_bytes: *available_bytes,
                operation_name: None,
            },
            Self::PowerConstraint {
                message,
                operation_name,
            } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "power_constraint".to_string(),
                message: message.clone(),
                locator: None,
                format: None,
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: Some(operation_name.clone()),
            },
            Self::ZipBombOrSecurity {
                message,
                locator,
                format,
            } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "zip_bomb_or_security".to_string(),
                message: message.clone(),
                locator: locator.clone(),
                format: format.clone(),
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
            Self::InternalPanic { message } => ErrorPayload {
                code: self.code().as_i32(),
                kind: "internal_panic".to_string(),
                message: message.clone(),
                locator: None,
                format: None,
                model_id: None,
                architecture: None,
                required_bytes: None,
                available_bytes: None,
                operation_name: None,
            },
        }
    }
}

impl From<std::io::Error> for FolioError {
    fn from(err: std::io::Error) -> Self {
        Self::StorageAccess {
            message: err.to_string(),
            locator: None,
        }
    }
}

/// JSON-serializable error record retrievable by Dart immediately after a non-zero FFI return code.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ErrorPayload {
    pub code: i32,
    pub kind: String,
    pub message: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub locator: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub format: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub model_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub architecture: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub required_bytes: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub available_bytes: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub operation_name: Option<String>,
}

thread_local! {
    static LAST_ERROR: RefCell<Option<ErrorPayload>> = const { RefCell::new(None) };
}

pub fn set_last_error(err: &FolioError) {
    let payload = err.to_payload();
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = Some(payload);
    });
}

pub fn clear_last_error() {
    LAST_ERROR.with(|slot| {
        *slot.borrow_mut() = None;
    });
}

pub fn last_error_payload() -> Option<ErrorPayload> {
    LAST_ERROR.with(|slot| slot.borrow().clone())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn error_codes_and_thread_local_payload_round_trip() {
        clear_last_error();
        assert!(last_error_payload().is_none());

        let err = FolioError::parse(
            "corrupted xml",
            Some("/docs/report.docx".into()),
            Some("docx".into()),
        );
        set_last_error(&err);

        let payload = last_error_payload().expect("payload stored");
        assert_eq!(payload.code, FolioErrorCode::DocumentParse.as_i32());
        assert_eq!(payload.kind, "document_parse");
        assert_eq!(payload.locator.as_deref(), Some("/docs/report.docx"));
        assert_eq!(payload.format.as_deref(), Some("docx"));

        clear_last_error();
        assert!(last_error_payload().is_none());
    }
}
