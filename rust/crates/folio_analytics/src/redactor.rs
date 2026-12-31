//! Linear-time DFA `SecretRedactor` matching `lib/services/secret_redactor.dart`.
//!
//! Uses Rust's `regex` finite-automaton engine (guaranteed O(N) runtime, zero catastrophic backtracking).

use std::sync::OnceLock;

use regex::Regex;

pub const REDACTED_MARKER: &str = "[REDACTED]";

struct CompiledRules {
    pem: Regex,
    auth_bearer: Regex,
    bare_bearer: Regex,
    api_key_header: Regex,
    cookie_header: Regex,
    json_kv: Regex,
    basic_auth: Regex,
    query_secret: Regex,
    provider_keys: Regex,
}

static RULES: OnceLock<CompiledRules> = OnceLock::new();

fn rules() -> &'static CompiledRules {
    RULES.get_or_init(|| CompiledRules {
        pem: Regex::new(
            r"(?s)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?(?:-----END [A-Z ]*PRIVATE KEY-----|$)",
        )
        .expect("valid pem regex"),
        auth_bearer: Regex::new(r#"(?i)(Authorization\s*[:=]\s*Bearer\s+)([^\s,;\]}"']+)"#)
            .expect("valid auth_bearer regex"),
        bare_bearer: Regex::new(r"(?i)(Bearer\s+)([A-Za-z0-9._\-~+/=]{8,})")
            .expect("valid bare_bearer regex"),
        api_key_header: Regex::new(
            r#"(?i)((?:x-api-key|api-key|x-auth-token)\s*[:=]\s*["']?)([^\s,;\]}"']+)"#,
        )
        .expect("valid api_key_header regex"),
        cookie_header: Regex::new(
            r"(?i)((?:Set-Cookie|Cookie|Proxy-Authorization)\s*:\s*)([^\r\n|]+)",
        )
        .expect("valid cookie_header regex"),
        json_kv: Regex::new(
            r#"(?i)(["']?(?:api[_-]?key|secret[_-]?key|access[_-]?token|auth[_-]?token)["']?\s*[:=]\s*["']?)([^"'\s,&}]+)"#,
        )
        .expect("valid json_kv regex"),
        basic_auth: Regex::new(r"(?i)(Basic\s+)([A-Za-z0-9+/=]{8,})")
            .expect("valid basic_auth regex"),
        query_secret: Regex::new(
            r#"(?i)([?&](?:key|token|access_token|id_token|password|passwd|secret|signature|sig)=)([^&\s"']+)"#,
        )
        .expect("valid query_secret regex"),
        provider_keys: Regex::new(
            r"\b(?:sk-ant-[A-Za-z0-9_\-]{6,}|sk-proj-[A-Za-z0-9_\-]{6,}|sk-[A-Za-z0-9_\-]{12,}|AIza[0-9A-Za-z_\-]{16,}|gsk_[A-Za-z0-9_\-]{12,}|xai-[A-Za-z0-9_\-]{12,})",
        )
        .expect("valid provider_keys regex"),
    })
}

/// Replaces all recognized API keys, Bearer/Basic tokens, cookies, PEM keys, and query secrets
/// with `[REDACTED]`.
pub fn redact_secrets(input: &str) -> String {
    if input.is_empty() {
        return String::new();
    }
    let r = rules();
    let s = r.pem.replace_all(input, REDACTED_MARKER);
    let s = r.auth_bearer.replace_all(&s, "${1}[REDACTED]");
    let s = r.bare_bearer.replace_all(&s, "${1}[REDACTED]");
    let s = r.api_key_header.replace_all(&s, "${1}[REDACTED]");
    let s = r.cookie_header.replace_all(&s, "${1}[REDACTED]");
    let s = r.json_kv.replace_all(&s, "${1}[REDACTED]");
    let s = r.basic_auth.replace_all(&s, "${1}[REDACTED]");
    let s = r.query_secret.replace_all(&s, "${1}[REDACTED]");
    let s = r.provider_keys.replace_all(&s, REDACTED_MARKER);
    s.into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redacts_all_secret_patterns_linear_time() {
        let sample = concat!(
            "Authorization: Bearer supersecret12345\n",
            "x-api-key: my-key-999\n",
            "Cookie: session=abc; theme=dark\n",
            "url=https://example.com/?key=topsecret&ok=1\n",
            "openai=sk-proj-abcdef1234567890\n",
            "-----BEGIN RSA PRIVATE KEY-----\nMIIE...\n-----END RSA PRIVATE KEY-----\n"
        );
        let out = redact_secrets(sample);
        assert!(!out.contains("supersecret12345"));
        assert!(!out.contains("my-key-999"));
        assert!(!out.contains("session=abc"));
        assert!(!out.contains("topsecret"));
        assert!(!out.contains("sk-proj-abcdef1234567890"));
        assert!(!out.contains("MIIE"));
        assert!(out.contains("ok=1"));
        assert!(out.contains("[REDACTED]"));
    }
}
