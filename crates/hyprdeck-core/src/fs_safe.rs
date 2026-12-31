//! Safe filesystem primitives: symlink- and mode-preserving atomic writes,
//! POSIX flock(2) advisory locking, SHA-1/SHA-256 hashing, and PID liveness checks.

use sha1::Sha1;
use sha2::{Digest, Sha256};
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

pub fn hex_lower(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

pub fn sha256_bytes(data: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(data);
    hex_lower(&hasher.finalize())
}

pub fn sha256_file(path: &Path) -> io::Result<String> {
    let mut f = File::open(path)?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 65536];
    loop {
        let n = f.read(&mut buf)?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hex_lower(&hasher.finalize()))
}

pub fn sha1_bytes(data: &[u8]) -> String {
    let mut hasher = Sha1::new();
    hasher.update(data);
    hex_lower(&hasher.finalize())
}

/// Resolve symlink target for writing so dotfiles symlinks are never replaced with regular files.
/// If `path` does not yet exist, resolves its parent directory if possible and keeps the filename.
pub fn resolve_write_target(path: &Path) -> PathBuf {
    if let Ok(canon) = fs::canonicalize(path) {
        return canon;
    }
    // Handle dangling symlink: if symlink_metadata succeeds and it's a symlink, follow read_link.
    if let Ok(meta) = fs::symlink_metadata(path) {
        if meta.file_type().is_symlink() {
            if let Ok(link_target) = fs::read_link(path) {
                let resolved = if link_target.is_absolute() {
                    link_target
                } else {
                    path.parent().unwrap_or_else(|| Path::new(".")).join(link_target)
                };
                return resolved;
            }
        }
    }
    if let (Some(parent), Some(fname)) = (path.parent(), path.file_name()) {
        if !parent.as_os_str().is_empty() {
            if let Ok(canon_parent) = fs::canonicalize(parent) {
                return canon_parent.join(fname);
            }
        }
    }
    path.to_path_buf()
}

/// Atomically write `data` to `target_path`, resolving symlinks, preserving permissions
/// (from `mode_source` or existing target), fsyncing, and renaming into place.
pub fn atomic_write_bytes(
    target_path: &Path,
    data: &[u8],
    mode_source: Option<&Path>,
) -> io::Result<()> {
    let resolved_target = resolve_write_target(target_path);
    let parent = resolved_target
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)?;

    let existing_mode: Option<u32> = if let Some(ms) = mode_source {
        fs::metadata(ms).ok().map(|m| m.mode() & 0o7777)
    } else {
        fs::metadata(&resolved_target).ok().map(|m| m.mode() & 0o7777)
    };

    let basename = resolved_target
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("file");
    let seq = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let tmp_path = parent.join(format!(".{basename}.hks-tmp-{}-{seq}", std::process::id()));

    let write_res = (|| -> io::Result<()> {
        let mut f = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(existing_mode.unwrap_or(0o644))
            .open(&tmp_path)?;
        f.write_all(data)?;
        f.sync_all()?;
        if let Some(mode) = existing_mode {
            fs::set_permissions(&tmp_path, fs::Permissions::from_mode(mode))?;
        }
        fs::rename(&tmp_path, &resolved_target)?;
        Ok(())
    })();

    if write_res.is_err() {
        let _ = fs::remove_file(&tmp_path);
    }
    write_res
}

/// Atomically write `data` to `target_path` with mode 0600 from creation.
pub fn write_private_bytes(target_path: &Path, data: &[u8]) -> io::Result<()> {
    let resolved_target = resolve_write_target(target_path);
    let parent = resolved_target
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)?;

    let basename = resolved_target
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("guard");
    let seq = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let tmp_path = parent.join(format!(".hyprdeck-guard-{basename}-{}-{seq}", std::process::id()));

    let write_res = (|| -> io::Result<()> {
        let mut f = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&tmp_path)?;
        fs::set_permissions(&tmp_path, fs::Permissions::from_mode(0o600))?;
        f.write_all(data)?;
        f.sync_all()?;
        fs::rename(&tmp_path, &resolved_target)?;
        Ok(())
    })();

    if write_res.is_err() {
        let _ = fs::remove_file(&tmp_path);
    }
    write_res
}

/// RAII advisory lock using POSIX/BSD `flock(2)` (interoperates with Python `fcntl.flock`).
pub struct FlockGuard {
    file: File,
}

impl FlockGuard {
    pub fn lock_exclusive(path: &Path, non_blocking: bool) -> io::Result<Self> {
        if let Some(parent) = path.parent() {
            if !parent.as_os_str().is_empty() {
                fs::create_dir_all(parent)?;
            }
        }
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .mode(0o600)
            .open(path)?;
        let flags = if non_blocking {
            libc::LOCK_EX | libc::LOCK_NB
        } else {
            libc::LOCK_EX
        };
        let rc = unsafe { libc::flock(file.as_raw_fd(), flags) };
        if rc != 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(Self { file })
    }
}

impl Drop for FlockGuard {
    fn drop(&mut self) {
        unsafe {
            let _ = libc::flock(self.file.as_raw_fd(), libc::LOCK_UN);
        }
    }
}

/// Resolve symlinks along all existing ancestor components even if the leaf doesn't exist yet
/// (equivalent to Python's `os.path.realpath`).
fn realpath_best_effort(path: &Path) -> PathBuf {
    if let Ok(canon) = fs::canonicalize(path) {
        return canon;
    }
    let mut tail: Vec<std::ffi::OsString> = Vec::new();
    let mut cur = path.to_path_buf();
    while !cur.exists() {
        if let Some(name) = cur.file_name() {
            tail.push(name.to_os_string());
        } else {
            break;
        }
        if !cur.pop() {
            break;
        }
    }
    let mut base = fs::canonicalize(&cur).unwrap_or(cur);
    for comp in tail.into_iter().rev() {
        base.push(comp);
    }
    base
}

/// Refuse backup directories located inside a configuration directory.
pub fn ensure_not_inside_config_dir(backup_dir: &Path, target_dir: &Path) -> Result<(), String> {
    let real_backup = realpath_best_effort(backup_dir);
    let real_target = realpath_best_effort(target_dir);
    if real_backup == real_target || real_backup.starts_with(&real_target) {
        return Err(format!(
            "Backup directory ({}) must never be inside the config directory ({}).",
            backup_dir.display(),
            target_dir.display()
        ));
    }
    Ok(())
}

/// Check if a Linux PID is alive (`kill(pid, 0)`).
pub fn pid_alive(pid: i32) -> bool {
    if pid <= 1 {
        return true;
    }
    let rc = unsafe { libc::kill(pid, 0) };
    if rc == 0 {
        return true;
    }
    let err = io::Error::last_os_error();
    err.raw_os_error() == Some(libc::EPERM)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;
    use tempfile::TempDir;

    #[test]
    fn atomic_write_preserves_symlink_and_mode() {
        let tmp = TempDir::new().unwrap();
        let real_file = tmp.path().join("real.lua");
        let link_file = tmp.path().join("hyprland.lua");
        fs::write(&real_file, b"old\n").unwrap();
        fs::set_permissions(&real_file, fs::Permissions::from_mode(0o600)).unwrap();
        symlink(&real_file, &link_file).unwrap();

        atomic_write_bytes(&link_file, b"new\n", None).unwrap();

        assert!(fs::symlink_metadata(&link_file).unwrap().file_type().is_symlink());
        assert_eq!(fs::read_to_string(&real_file).unwrap(), "new\n");
        let mode = fs::metadata(&real_file).unwrap().mode() & 0o7777;
        assert_eq!(mode, 0o600);
    }

    #[test]
    fn flock_non_blocking_detects_contention() {
        let tmp = TempDir::new().unwrap();
        let lock_path = tmp.path().join("restore.lock");
        let _g1 = FlockGuard::lock_exclusive(&lock_path, true).unwrap();
        let g2 = FlockGuard::lock_exclusive(&lock_path, true);
        assert!(g2.is_err());
    }
}
