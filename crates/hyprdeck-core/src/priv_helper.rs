//! Fail-closed discovery and verification of the root-owned privileged helper binary.

use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};

/// Standard system locations for the root-owned `hyprdeck-priv-helper` binary.
pub const PRIV_HELPER_CANDIDATES: &[&str] = &[
    "/usr/local/libexec/hyprdeck-priv-helper",
    "/usr/libexec/hyprdeck-priv-helper",
    "/usr/lib/hyprdeck/hyprdeck-priv-helper",
];

/// Verifies a candidate path is a regular (non-symlink), root-owned, executable
/// file that is neither group- nor world-writable.
pub fn is_valid_root_helper(path: &Path) -> bool {
    let Ok(meta) = fs::symlink_metadata(path) else {
        return false;
    };
    let mode = meta.mode();
    meta.file_type().is_file()
        && meta.uid() == 0
        && (mode & 0o022) == 0
        && (mode & 0o111) != 0
}

/// Resolves the installed root-owned `hyprdeck-priv-helper` binary.
///
/// Fails closed if no verified root-owned binary is installed — never falls back
/// to a user-writable path in the repository or home directory.
pub fn resolve_priv_helper() -> Result<PathBuf, String> {
    for candidate in PRIV_HELPER_CANDIDATES {
        let path = Path::new(candidate);
        if is_valid_root_helper(path) {
            return Ok(path.to_path_buf());
        }
    }
    Err(
        "Privileged helper is not installed or not root-owned. Run './scripts/install-priv-helper' to install /usr/local/libexec/hyprdeck-priv-helper."
            .to_string(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn rejects_user_owned_file_and_missing_paths() {
        let tmp = env::temp_dir().join(format!("hyprdeck_priv_check_{}", std::process::id()));
        fs::write(&tmp, "#!/bin/sh\n").unwrap();
        fs::set_permissions(&tmp, fs::Permissions::from_mode(0o755)).unwrap();
        // Unless running tests as root, a user-owned file MUST be rejected.
        if unsafe { libc::geteuid() } != 0 {
            assert!(!is_valid_root_helper(&tmp));
        }
        let _ = fs::remove_file(&tmp);
        assert!(!is_valid_root_helper(Path::new("/nonexistent/hyprdeck-priv-helper")));
    }
}
