//! Minimal, root-owned privileged helper invoked via `pkexec` for HyprDeck.
//!
//! Supported actions:
//!   hyprdeck-priv-helper epp <preference>
//!   hyprdeck-priv-helper turbo <on|off>
//!   hyprdeck-priv-helper lid <suspend|lock|ignore>
//!   hyprdeck-priv-helper set-gecos <username> <display-name>
//!   hyprdeck-priv-helper set-avatar <username> <src-png-path>
//!   hyprdeck-priv-helper remove-avatar <username>
//!   hyprdeck-priv-helper passwd <username>   (reads `current\nnew\n` from stdin)
//!
//! Security invariants:
//! - When `euid == 0`, sysfs root is ALWAYS `/sys` and system paths are hardcoded.
//! - All user-mutating actions (`set-gecos`, `set-avatar`, `remove-avatar`, `passwd`)
//!   require `PKEXEC_UID` to match the target username's UID so an unprivileged caller
//!   can only modify their own account.
//! - Password bytes are NEVER passed on argv; `passwd` reads stdin, verifies the current
//!   password with `/usr/bin/unix_chkpwd`, and updates via `/usr/bin/chpasswd` over stdin.

use std::env;
use std::ffi::CString;
use std::fs::{self, OpenOptions};
use std::io::{self, BufRead, Read, Write};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode, Stdio};

const MAX_AVATAR_BYTES: usize = 8 * 1024 * 1024;
const PNG_MAGIC: &[u8; 8] = b"\x89PNG\r\n\x1a\n";

fn is_root() -> bool {
    unsafe { libc::geteuid() == 0 }
}

fn resolve_sysfs_root() -> PathBuf {
    if is_root() {
        return PathBuf::from("/sys");
    }
    env::var("HYPRDECK_POWER_SYSFS_ROOT")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/sys"))
}

fn is_cpu_dir_name(name: &str) -> bool {
    let Some(rest) = name.strip_prefix("cpu") else {
        return false;
    };
    !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_digit())
}

fn find_cpu_dirs(sysfs_root: &Path) -> Vec<PathBuf> {
    let base = sysfs_root.join("devices/system/cpu");
    let Ok(rd) = fs::read_dir(&base) else {
        return Vec::new();
    };
    let mut dirs: Vec<PathBuf> = rd
        .filter_map(|e| e.ok())
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().to_string();
            let path = e.path();
            if is_cpu_dir_name(&name) && path.is_dir() {
                Some(path)
            } else {
                None
            }
        })
        .collect();
    dirs.sort();
    dirs
}

fn handle_epp(sysfs_root: &Path, value: &str) -> Result<(), String> {
    let cpu_dirs = find_cpu_dirs(sysfs_root);
    if cpu_dirs.is_empty() {
        return Err("no CPU directories found".into());
    }
    let mut allowed: Vec<String> = Vec::new();
    for cdir in &cpu_dirs {
        let avail = cdir.join("cpufreq/energy_performance_available_preferences");
        if let Ok(raw) = fs::read_to_string(&avail) {
            allowed = raw.split_whitespace().map(|s| s.to_string()).collect();
            if !allowed.is_empty() {
                break;
            }
        }
    }
    if allowed.is_empty() || !allowed.iter().any(|v| v == value) {
        return Err(format!(
            "EPP value '{value}' not in allowed whitelist {allowed:?}"
        ));
    }
    let mut wrote = 0usize;
    for cdir in &cpu_dirs {
        let pref = cdir.join("cpufreq/energy_performance_preference");
        if pref.is_file() {
            fs::write(&pref, format!("{value}\n"))
                .map_err(|e| format!("failed writing {}: {e}", pref.display()))?;
            wrote += 1;
        }
    }
    if wrote == 0 {
        return Err("no writable energy_performance_preference files".into());
    }
    Ok(())
}

fn handle_turbo(sysfs_root: &Path, mode: &str) -> Result<(), String> {
    let val = match mode {
        "on" => "0\n",
        "off" => "1\n",
        other => {
            return Err(format!(
                "turbo argument must be 'on' or 'off', got '{other}'"
            ))
        }
    };
    let path = sysfs_root.join("devices/system/cpu/intel_pstate/no_turbo");
    if !path.is_file() {
        return Err("intel_pstate/no_turbo not present".into());
    }
    fs::write(&path, val).map_err(|e| format!("failed writing {}: {e}", path.display()))
}

fn atomic_write_mode(dest: &Path, bytes: &[u8], mode: u32) -> Result<(), String> {
    let parent = dest
        .parent()
        .ok_or_else(|| format!("destination has no parent: {}", dest.display()))?;
    fs::create_dir_all(parent)
        .map_err(|e| format!("failed creating {}: {e}", parent.display()))?;
    let fname = dest
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("tmp");
    let tmp = parent.join(format!(".{fname}.tmp.{}", std::process::id()));
    let write_res = (|| -> io::Result<()> {
        let mut f = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(mode)
            .open(&tmp)?;
        f.write_all(bytes)?;
        f.sync_all()?;
        drop(f);
        fs::set_permissions(&tmp, fs::Permissions::from_mode(mode))?;
        fs::rename(&tmp, dest)?;
        Ok(())
    })();
    if let Err(e) = write_res {
        let _ = fs::remove_file(&tmp);
        return Err(format!("atomic write to {} failed: {e}", dest.display()));
    }
    Ok(())
}

fn handle_lid(mode: &str) -> Result<(), String> {
    if !matches!(mode, "suspend" | "lock" | "ignore") {
        return Err(format!(
            "lid mode must be suspend|lock|ignore, got '{mode}'"
        ));
    }
    let conf_path = Path::new("/etc/systemd/logind.conf.d/99-hyprdeck-lid.conf");
    let content = format!(
        "# Managed by HyprDeck Settings\n[Login]\nHandleLidSwitch={mode}\nHandleLidSwitchExternalPower={mode}\n"
    );
    atomic_write_mode(conf_path, content.as_bytes(), 0o644)?;

    let systemctl = if Path::new("/usr/bin/systemctl").exists() {
        "/usr/bin/systemctl"
    } else {
        "systemctl"
    };
    let out = Command::new(systemctl)
        .args(["kill", "-s", "HUP", "systemd-logind"])
        .output()
        .map_err(|e| format!("failed invoking systemctl: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(format!("systemctl reload failed: {}", err.trim()));
    }
    Ok(())
}

fn validate_username(username: &str) -> Result<(), String> {
    if username.is_empty() || username.len() > 32 {
        return Err("invalid username length".into());
    }
    let mut chars = username.chars();
    let first = chars.next().unwrap();
    if !(first.is_ascii_lowercase() || first == '_') {
        return Err("invalid username format".into());
    }
    if !chars.all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '_' || c == '-') {
        return Err("invalid username characters".into());
    }
    Ok(())
}

fn lookup_uid(username: &str) -> Result<u32, String> {
    validate_username(username)?;
    let c_name = CString::new(username).map_err(|_| "invalid username".to_string())?;
    let pw = unsafe { libc::getpwnam(c_name.as_ptr()) };
    if pw.is_null() {
        return Err(format!("user '{username}' not found"));
    }
    Ok(unsafe { (*pw).pw_uid })
}

/// Ensures an unprivileged caller invoking via `pkexec` can ONLY modify their own user account.
fn verify_self_target(username: &str) -> Result<u32, String> {
    let target_uid = lookup_uid(username)?;
    if target_uid == 0 {
        return Err("modifying root account is not permitted".into());
    }
    if let Ok(raw_pkexec_uid) = env::var("PKEXEC_UID") {
        let caller_uid: u32 = raw_pkexec_uid
            .trim()
            .parse()
            .map_err(|_| "invalid PKEXEC_UID environment".to_string())?;
        if caller_uid != target_uid {
            return Err("caller may only modify their own account".into());
        }
    } else if is_root() {
        return Err("missing PKEXEC_UID; must be invoked via pkexec".into());
    }
    Ok(target_uid)
}

fn validate_display_name(name: &str) -> Result<String, String> {
    let trimmed = name.trim();
    if trimmed.len() > 128 {
        return Err("display name must be at most 128 bytes".into());
    }
    if trimmed
        .chars()
        .any(|c| c.is_control() || matches!(c, ':' | ',' | '='))
    {
        return Err("display name cannot contain control characters, ':', ',', or '='".into());
    }
    Ok(trimmed.to_string())
}

fn handle_set_gecos(username: &str, raw_name: &str) -> Result<(), String> {
    verify_self_target(username)?;
    let clean = validate_display_name(raw_name)?;
    let out = Command::new("/usr/bin/usermod")
        .args(["-c", &clean, username])
        .output()
        .map_err(|e| format!("failed invoking usermod: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(format!("usermod failed: {}", err.trim()));
    }
    Ok(())
}

fn validate_png_bytes(bytes: &[u8]) -> Result<(), String> {
    if bytes.is_empty() {
        return Err("avatar file is empty".into());
    }
    if bytes.len() > MAX_AVATAR_BYTES {
        return Err("avatar file exceeds 8 MB limit".into());
    }
    if bytes.len() < PNG_MAGIC.len() || &bytes[..8] != PNG_MAGIC {
        return Err("avatar file must be a valid PNG image".into());
    }
    Ok(())
}

fn update_accounts_service_user_file(user_file: &Path, icon_path: Option<&str>) -> Result<(), String> {
    let existing = fs::read_to_string(user_file).unwrap_or_default();
    let lines: Vec<String> = if existing.is_empty() {
        vec!["[User]".to_string()]
    } else {
        existing.lines().map(|l| l.to_string()).collect()
    };

    let mut in_user_section = false;
    let mut user_section_end = lines.len();
    let mut found_user_section = false;
    let mut replaced = false;
    let mut out_lines: Vec<String> = Vec::with_capacity(lines.len() + 2);

    for (idx, line) in lines.iter().enumerate() {
        let trimmed = line.trim();
        if trimmed.starts_with('[') && trimmed.ends_with(']') {
            if in_user_section {
                user_section_end = out_lines.len();
            }
            in_user_section = trimmed == "[User]";
            if in_user_section {
                found_user_section = true;
            }
            out_lines.push(line.clone());
            continue;
        }
        if in_user_section && trimmed.starts_with("Icon=") {
            replaced = true;
            if let Some(ip) = icon_path {
                out_lines.push(format!("Icon={ip}"));
            }
            continue;
        }
        out_lines.push(line.clone());
        if in_user_section && idx + 1 == lines.len() {
            user_section_end = out_lines.len();
        }
    }

    if !replaced {
        if let Some(ip) = icon_path {
            if !found_user_section {
                out_lines.push("[User]".to_string());
                out_lines.push(format!("Icon={ip}"));
            } else {
                out_lines.insert(user_section_end.min(out_lines.len()), format!("Icon={ip}"));
            }
        }
    }

    let mut content = out_lines.join("\n");
    if !content.ends_with('\n') {
        content.push('\n');
    }
    atomic_write_mode(user_file, content.as_bytes(), 0o644)
}

fn read_verified_avatar_source(src: &Path, expected_uid: Option<u32>) -> Result<Vec<u8>, String> {
    let mut file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW | libc::O_CLOEXEC)
        .open(src)
        .map_err(|e| format!("cannot open avatar source (symlinks not allowed): {e}"))?;
    let meta = file
        .metadata()
        .map_err(|e| format!("cannot stat avatar source: {e}"))?;
    if !meta.file_type().is_file() {
        return Err("avatar source must be a regular file".into());
    }
    if let Some(uid) = expected_uid {
        if meta.uid() != uid {
            return Err("avatar source must be owned by the invoking user".into());
        }
    }
    if meta.len() > MAX_AVATAR_BYTES as u64 {
        return Err("avatar file exceeds 8 MB limit".into());
    }
    let mut bytes = Vec::with_capacity(meta.len().min(MAX_AVATAR_BYTES as u64) as usize);
    let mut limited = (&mut file).take((MAX_AVATAR_BYTES as u64) + 1);
    limited
        .read_to_end(&mut bytes)
        .map_err(|e| format!("failed reading avatar source: {e}"))?;
    validate_png_bytes(&bytes)?;
    Ok(bytes)
}

fn handle_set_avatar(username: &str, src_path: &str) -> Result<(), String> {
    let target_uid = verify_self_target(username)?;
    let expected_uid = if is_root() { Some(target_uid) } else { None };
    let bytes = read_verified_avatar_source(Path::new(src_path), expected_uid)?;

    let icon_dest = Path::new("/var/lib/AccountsService/icons").join(username);
    atomic_write_mode(&icon_dest, &bytes, 0o644)?;

    let user_file = Path::new("/var/lib/AccountsService/users").join(username);
    let icon_s = icon_dest.to_string_lossy().to_string();
    update_accounts_service_user_file(&user_file, Some(&icon_s))
}

fn handle_remove_avatar(username: &str) -> Result<(), String> {
    verify_self_target(username)?;
    let icon_dest = Path::new("/var/lib/AccountsService/icons").join(username);
    if icon_dest.exists() {
        fs::remove_file(&icon_dest)
            .map_err(|e| format!("failed removing AccountsService icon: {e}"))?;
    }
    let user_file = Path::new("/var/lib/AccountsService/users").join(username);
    if user_file.exists() {
        update_accounts_service_user_file(&user_file, None)?;
    }
    Ok(())
}

fn parse_passwd_stdin(raw: &str) -> Result<(String, String), String> {
    let mut lines = raw.split('\n');
    let cur = lines
        .next()
        .unwrap_or("")
        .trim_end_matches('\r')
        .to_string();
    let next = lines
        .next()
        .unwrap_or("")
        .trim_end_matches('\r')
        .to_string();
    if cur.is_empty() {
        return Err("current password is required".into());
    }
    if next.is_empty() {
        return Err("new password cannot be empty".into());
    }
    if cur.contains('\0') || next.contains('\0') {
        return Err("passwords cannot contain NUL bytes".into());
    }
    if next.len() > 256 || cur.len() > 256 {
        return Err("password exceeds maximum length".into());
    }
    Ok((cur, next))
}

fn handle_passwd(username: &str) -> Result<(), String> {
    verify_self_target(username)?;

    let stdin = io::stdin();
    let mut lock = stdin.lock();
    let mut l1 = String::new();
    let mut l2 = String::new();
    lock.read_line(&mut l1)
        .map_err(|e| format!("failed reading stdin: {e}"))?;
    lock.read_line(&mut l2)
        .map_err(|e| format!("failed reading stdin: {e}"))?;
    let raw = format!("{l1}{l2}");
    let (current_pw, new_pw) = parse_passwd_stdin(&raw)?;

    // Step 1: Verify current password using PAM's unix_chkpwd over stdin.
    let mut chk = Command::new("/usr/bin/unix_chkpwd")
        .args([username, "nonull"])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("failed invoking unix_chkpwd: {e}"))?;
    if let Some(mut stdin) = chk.stdin.take() {
        let mut payload = current_pw.into_bytes();
        payload.push(0);
        let _ = stdin.write_all(&payload);
        payload.fill(0);
    }
    let chk_status = chk
        .wait()
        .map_err(|e| format!("failed waiting for unix_chkpwd: {e}"))?;
    if !chk_status.success() {
        return Err("Current password is incorrect.".into());
    }

    // Step 2: Update password via chpasswd over stdin (never argv).
    let mut chp = Command::new("/usr/bin/chpasswd")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("failed invoking chpasswd: {e}"))?;
    if let Some(mut stdin) = chp.stdin.take() {
        let mut line = format!("{username}:{new_pw}\n").into_bytes();
        let write_err = stdin.write_all(&line).err();
        line.fill(0);
        if let Some(e) = write_err {
            return Err(format!("failed writing to chpasswd: {e}"));
        }
    }
    let out = chp
        .wait_with_output()
        .map_err(|e| format!("failed waiting for chpasswd: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        let clean = err.trim();
        return Err(if clean.is_empty() {
            "Failed to update password.".into()
        } else {
            format!("Failed to update password: {clean}")
        });
    }
    Ok(())
}

fn run(args: &[String]) -> Result<(), String> {
    let Some(action) = args.first().map(|s| s.as_str()) else {
        return Err("usage: hyprdeck-priv-helper <epp|turbo|lid|set-gecos|set-avatar|remove-avatar|passwd> ...".into());
    };
    let sysfs_root = resolve_sysfs_root();
    match action {
        "epp" => {
            if args.len() != 2 {
                return Err("usage: hyprdeck-priv-helper epp <value>".into());
            }
            handle_epp(&sysfs_root, &args[1])
        }
        "turbo" => {
            if args.len() != 2 {
                return Err("usage: hyprdeck-priv-helper turbo <on|off>".into());
            }
            handle_turbo(&sysfs_root, &args[1])
        }
        "lid" => {
            if args.len() != 2 {
                return Err("usage: hyprdeck-priv-helper lid <suspend|lock|ignore>".into());
            }
            handle_lid(&args[1])
        }
        "set-gecos" => {
            if args.len() != 3 {
                return Err("usage: hyprdeck-priv-helper set-gecos <username> <display-name>".into());
            }
            handle_set_gecos(&args[1], &args[2])
        }
        "set-avatar" => {
            if args.len() != 3 {
                return Err("usage: hyprdeck-priv-helper set-avatar <username> <src-png-path>".into());
            }
            handle_set_avatar(&args[1], &args[2])
        }
        "remove-avatar" => {
            if args.len() != 2 {
                return Err("usage: hyprdeck-priv-helper remove-avatar <username>".into());
            }
            handle_remove_avatar(&args[1])
        }
        "passwd" => {
            if args.len() != 2 {
                return Err("usage: hyprdeck-priv-helper passwd <username>".into());
            }
            handle_passwd(&args[1])
        }
        other => Err(format!("unknown action '{other}'")),
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(msg) => {
            eprintln!("hyprdeck-priv-helper: {msg}");
            ExitCode::from(1)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_cpu_dirs_and_writes_epp_and_turbo() {
        let base = env::temp_dir().join(format!("hyprdeck_priv_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        let cpu0 = base.join("devices/system/cpu/cpu0/cpufreq");
        let pstate = base.join("devices/system/cpu/intel_pstate");
        fs::create_dir_all(&cpu0).unwrap();
        fs::create_dir_all(&pstate).unwrap();
        fs::write(
            cpu0.join("energy_performance_available_preferences"),
            "default performance balance_performance balance_power power\n",
        )
        .unwrap();
        fs::write(cpu0.join("energy_performance_preference"), "balance_performance\n").unwrap();
        fs::write(pstate.join("no_turbo"), "0\n").unwrap();

        assert!(handle_epp(&base, "power").is_ok());
        assert_eq!(
            fs::read_to_string(cpu0.join("energy_performance_preference")).unwrap(),
            "power\n"
        );
        assert!(handle_epp(&base, "bogus").is_err());

        assert!(handle_turbo(&base, "off").is_ok());
        assert_eq!(fs::read_to_string(pstate.join("no_turbo")).unwrap(), "1\n");
        assert!(handle_turbo(&base, "on").is_ok());
        assert_eq!(fs::read_to_string(pstate.join("no_turbo")).unwrap(), "0\n");
        assert!(handle_turbo(&base, "maybe").is_err());

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn validates_usernames_display_names_png_and_passwd_stdin() {
        assert!(validate_username("delata").is_ok());
        assert!(validate_username("user_1-a").is_ok());
        assert!(validate_username("Root").is_err());
        assert!(validate_username("../etc").is_err());

        assert_eq!(validate_display_name("  Alex Rivera  ").unwrap(), "Alex Rivera");
        assert!(validate_display_name("Bad:Name").is_err());
        assert!(validate_display_name("Bad,Name").is_err());
        assert!(validate_display_name("Bad\nName").is_err());

        let mut png = PNG_MAGIC.to_vec();
        png.extend_from_slice(&[0u8; 32]);
        assert!(validate_png_bytes(&png).is_ok());
        assert!(validate_png_bytes(b"not a png").is_err());

        let (c, n) = parse_passwd_stdin("oldpass\nnewpass123\n").unwrap();
        assert_eq!(c, "oldpass");
        assert_eq!(n, "newpass123");
        assert!(parse_passwd_stdin("\nnewpass\n").is_err());
        assert!(parse_passwd_stdin("oldpass\n\n").is_err());
    }

    #[test]
    fn updates_accounts_service_user_file_idempotently() {
        let base = env::temp_dir().join(format!("hyprdeck_as_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        fs::create_dir_all(&base).unwrap();
        let f = base.join("delata");

        update_accounts_service_user_file(&f, Some("/var/lib/AccountsService/icons/delata"))
            .unwrap();
        let c1 = fs::read_to_string(&f).unwrap();
        assert!(c1.contains("[User]"));
        assert!(c1.contains("Icon=/var/lib/AccountsService/icons/delata"));

        update_accounts_service_user_file(&f, Some("/var/lib/AccountsService/icons/delata"))
            .unwrap();
        let c2 = fs::read_to_string(&f).unwrap();
        assert_eq!(c1, c2);

        update_accounts_service_user_file(&f, None).unwrap();
        let c3 = fs::read_to_string(&f).unwrap();
        assert!(!c3.contains("Icon="));

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn avatar_source_rejects_symlinks_and_wrong_owner() {
        let base = env::temp_dir().join(format!("hyprdeck_avatar_sec_{}", std::process::id()));
        let _ = fs::remove_dir_all(&base);
        fs::create_dir_all(&base).unwrap();

        let real_png = base.join("real.png");
        let mut png = PNG_MAGIC.to_vec();
        png.extend_from_slice(&[0u8; 32]);
        fs::write(&real_png, &png).unwrap();

        let link_png = base.join("link.png");
        std::os::unix::fs::symlink(&real_png, &link_png).unwrap();

        let my_uid = unsafe { libc::getuid() };
        assert!(read_verified_avatar_source(&real_png, Some(my_uid)).is_ok());
        assert!(read_verified_avatar_source(&real_png, Some(my_uid.wrapping_add(1))).is_err());
        assert!(read_verified_avatar_source(&link_png, Some(my_uid)).is_err());

        let _ = fs::remove_dir_all(&base);
    }
}
