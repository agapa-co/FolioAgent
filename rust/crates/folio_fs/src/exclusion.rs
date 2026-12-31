use globset::{GlobBuilder, GlobMatcher};
use serde::{Deserialize, Serialize};

/// Mirror of Dart `FolderExclusion` rule properties required for path filtering.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ExclusionRule {
    pub pattern: String,
    #[serde(default)]
    pub is_directory: bool,
}

/// Normalizes a relative path by converting `\` to `/`, collapsing `//`, and
/// stripping leading `./`, leading `/`, and trailing `/` (exact parity with Dart `ExclusionMatcher`).
pub fn normalize_relative_path(path: &str) -> String {
    let mut s = path.trim().replace('\\', "/");
    while s.contains("//") {
        s = s.replace("//", "/");
    }
    if let Some(stripped) = s.strip_prefix("./") {
        s = stripped.to_string();
    }
    while let Some(stripped) = s.strip_prefix('/') {
        s = stripped.to_string();
    }
    while let Some(stripped) = s.strip_suffix('/') {
        s = stripped.to_string();
    }
    s
}

enum CompiledRule {
    /// Root-anchored exact file match (`/path/to/file.txt`), never matches directories.
    RootAnchoredExact { pattern: String },
    /// Single-segment exact match (matches any path segment).
    SegmentExact { segment: String },
    /// Multi-segment prefix match (`raw == path || path.starts_with(raw + "/")`).
    PrefixExact {
        prefix: String,
        prefix_slash: String,
    },
    /// Single-segment glob (`*.tmp`, `temp_?.csv`) applied to every path segment.
    SegmentGlob { matcher: GlobMatcher },
    /// Full-path glob (`drafts/**`, `**/*.bak`, `logs/run_?.txt`).
    PathGlob { matcher: GlobMatcher },
}

/// Compiled `globset`-backed matcher with 100% parity with Dart `ExclusionMatcher`.
pub struct ExclusionMatcher {
    rules: Vec<CompiledRule>,
    case_sensitive: bool,
}

impl ExclusionMatcher {
    pub fn new(exclusions: &[ExclusionRule], case_sensitive: bool) -> Self {
        let mut rules = Vec::with_capacity(exclusions.len());
        for rule in exclusions {
            let trimmed_raw = rule.pattern.trim().replace('\\', "/");
            let is_root_anchored_exact = !rule.is_directory && trimmed_raw.starts_with('/');
            let raw_pattern = normalize_relative_path(&rule.pattern);
            if raw_pattern.is_empty() {
                continue;
            }

            if is_root_anchored_exact {
                rules.push(CompiledRule::RootAnchoredExact {
                    pattern: normalize_case(&raw_pattern, case_sensitive),
                });
                continue;
            }

            let has_glob = raw_pattern.contains('*') || raw_pattern.contains('?');
            let has_slash = raw_pattern.contains('/');

            if !has_glob {
                if !has_slash {
                    rules.push(CompiledRule::SegmentExact {
                        segment: normalize_case(&raw_pattern, case_sensitive),
                    });
                } else {
                    let prefix = normalize_case(&raw_pattern, case_sensitive);
                    let prefix_slash = format!("{prefix}/");
                    rules.push(CompiledRule::PrefixExact {
                        prefix,
                        prefix_slash,
                    });
                }
                continue;
            }

            // Escape globset meta-characters that Dart's `ExclusionMatcher` treats literally (`[`, `]`, `{`, `}`).
            let escaped = escape_non_dart_glob_chars(&raw_pattern);
            if let Ok(glob) = GlobBuilder::new(&escaped)
                .literal_separator(true)
                .case_insensitive(!case_sensitive)
                .build()
            {
                let matcher = glob.compile_matcher();
                if !has_slash {
                    rules.push(CompiledRule::SegmentGlob { matcher });
                } else {
                    rules.push(CompiledRule::PathGlob { matcher });
                }
            }
        }

        Self {
            rules,
            case_sensitive,
        }
    }

    #[inline]
    pub fn is_empty(&self) -> bool {
        self.rules.is_empty()
    }

    /// Returns `true` if `relative_path` matches any compiled exclusion rule.
    pub fn is_excluded(&self, relative_path: &str, is_directory: bool) -> bool {
        if self.rules.is_empty() {
            return false;
        }
        let normalized = normalize_relative_path(relative_path);
        if normalized.is_empty() {
            return false;
        }

        let cmp_path = if self.case_sensitive {
            None
        } else {
            Some(normalized.to_lowercase())
        };
        let effective = cmp_path.as_deref().unwrap_or(&normalized);

        for rule in &self.rules {
            let matched = match rule {
                CompiledRule::RootAnchoredExact { pattern } => {
                    !is_directory && effective == pattern
                }
                CompiledRule::SegmentExact { segment } => {
                    effective.split('/').any(|seg| seg == segment)
                }
                CompiledRule::PrefixExact {
                    prefix,
                    prefix_slash,
                } => effective == prefix || effective.starts_with(prefix_slash.as_str()),
                CompiledRule::SegmentGlob { matcher } => {
                    normalized.split('/').any(|seg| matcher.is_match(seg))
                }
                CompiledRule::PathGlob { matcher } => matcher.is_match(&normalized),
            };
            if matched {
                return true;
            }
        }
        false
    }
}

fn normalize_case(value: &str, case_sensitive: bool) -> String {
    if case_sensitive {
        value.to_string()
    } else {
        value.to_lowercase()
    }
}

/// Dart's `ExclusionMatcher` only interprets `*`, `**`, and `?` as wildcards;
/// brackets and braces (`[`, `]`, `{`, `}`) are matched literally.
fn escape_non_dart_glob_chars(pattern: &str) -> String {
    let mut out = String::with_capacity(pattern.len() + 8);
    for ch in pattern.chars() {
        match ch {
            '[' | ']' | '{' | '}' | '\\' => {
                out.push('\\');
                out.push(ch);
            }
            _ => out.push(ch),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(pattern: &str, is_directory: bool) -> ExclusionRule {
        ExclusionRule {
            pattern: pattern.to_string(),
            is_directory,
        }
    }

    #[test]
    fn directory_segment_and_prefix_rules() {
        let matcher = ExclusionMatcher::new(
            &[
                rule("node_modules", true),
                rule(".git", true),
                rule("build/cache", true),
            ],
            false,
        );
        assert!(matcher.is_excluded("node_modules", true));
        assert!(matcher.is_excluded("packages/app/node_modules/pkg/index.js", false));
        assert!(matcher.is_excluded(".git/HEAD", false));
        assert!(matcher.is_excluded("build/cache/index.bin", false));
        assert!(!matcher.is_excluded("build/output/readme.md", false));
        assert!(!matcher.is_excluded("src/main.dart", false));
    }

    #[test]
    fn wildcard_glob_rules_star_double_star_question() {
        let matcher = ExclusionMatcher::new(
            &[
                rule("*.tmp", false),
                rule("drafts/**", false),
                rule("**/*.bak", false),
                rule("logs/run_?.txt", false),
            ],
            false,
        );
        assert!(matcher.is_excluded("scratch.tmp", false));
        assert!(matcher.is_excluded("nested/dir/scratch.tmp", false));
        assert!(matcher.is_excluded("drafts/v1/notes.md", false));
        assert!(matcher.is_excluded("a/b/c/data.bak", false));
        assert!(matcher.is_excluded("root.bak", false));
        assert!(matcher.is_excluded("logs/run_1.txt", false));
        assert!(!matcher.is_excluded("logs/run_12.txt", false));
        assert!(!matcher.is_excluded("docs/final.md", false));
    }

    #[test]
    fn windows_backslashes_and_root_anchored_exact_file() {
        let matcher = ExclusionMatcher::new(
            &[
                rule(r"private\secrets", false),
                rule("/notes/todo.md", false),
            ],
            false,
        );
        assert!(matcher.is_excluded(r"private\secrets\keys.txt", false));
        assert!(matcher.is_excluded("private/secrets/keys.txt", false));
        assert!(matcher.is_excluded("notes/todo.md", false));
        assert!(!matcher.is_excluded("notes/todo.md", true));
        assert!(!matcher.is_excluded("sub/notes/todo.md", false));
    }

    #[test]
    fn case_sensitivity_parity() {
        let insensitive = ExclusionMatcher::new(&[rule("*.TMP", false)], false);
        let sensitive = ExclusionMatcher::new(&[rule("*.TMP", false)], true);

        assert!(insensitive.is_excluded("file.tmp", false));
        assert!(!sensitive.is_excluded("file.tmp", false));
        assert!(sensitive.is_excluded("file.TMP", false));
    }
}
