//! Unified diff generator matching Python difflib.unified_diff output.

use similar::TextDiff;

pub const MAX_DIFF_LINES: usize = 400;
pub const MAX_DIFF_BYTES: usize = 1024 * 1024; // 1 MiB

/// Generate a unified diff with `a/<file_path>` and `b/<file_path>` headers.
pub fn generate_unified_diff(before: &str, after: &str, file_path: &str) -> String {
    if before == after {
        return String::new();
    }
    let from = format!("a/{file_path}");
    let to = format!("b/{file_path}");
    TextDiff::from_lines(before, after)
        .unified_diff()
        .context_radius(3)
        .header(&from, &to)
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unified_diff_empty_when_identical() {
        assert_eq!(generate_unified_diff("a\nb\n", "a\nb\n", "x.lua"), "");
    }

    #[test]
    fn unified_diff_has_headers_and_changes() {
        let d = generate_unified_diff("a\nb\n", "a\nc\n", "x.lua");
        assert!(d.contains("--- a/x.lua"));
        assert!(d.contains("+++ b/x.lua"));
        assert!(d.contains("-b"));
        assert!(d.contains("+c"));
    }
}
