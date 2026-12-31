//! User & Account management backend for HyprDeck Settings.
//!
//! Commands:
//!   user-state
//!   user set-display-name <name>
//!   user set-hostname <hostname>
//!   user set-avatar <src-image-path>
//!   user remove-avatar
//!   user set-password                (reads `current\nnew\n` from stdin)
//!   user set-lockscreen-profile <always|typing>

use crate::util::{atomic_write_bytes, home_dir, run_cmd_timeout, run_cmd_timeout_full, xdg_config_home};
use hyprdeck_core::priv_helper::resolve_priv_helper;
use serde::Serialize;
use serde_json::{json, Value};
use std::env;
use std::fs;
use std::io::{self, BufRead, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, UNIX_EPOCH};

#[derive(Serialize, Debug, Clone)]
pub struct UserState {
    pub ok: bool,
    pub username: String,
    pub display_name: String,
    pub hostname: String,
    pub uid: u32,
    pub gid: u32,
    pub groups: Vec<String>,
    pub is_sudoer: bool,
    pub shell: String,
    pub home: String,
    pub autologin_tty1: bool,
    pub avatar_path: String,
    pub avatar_mtime: u64,
    pub has_avatar: bool,
    pub initials: String,
    pub priv_helper_installed: bool,
    pub lockscreen_always_show_profile: bool,
}

fn emit(val: Value, ok: bool) -> i32 {
    println!("{val}");
    if ok { 0 } else { 1 }
}

fn lockscreen_settings_path() -> PathBuf {
    xdg_config_home().join("quickshell/data/lockscreen-settings.json")
}

pub(crate) fn read_lockscreen_always_show(path: &Path) -> bool {
    let Ok(raw) = fs::read_to_string(path) else {
        return false;
    };
    let Ok(v) = serde_json::from_str::<Value>(&raw) else {
        return false;
    };
    v.get("showProfileAlways")
        .and_then(|b| b.as_bool())
        .unwrap_or(false)
}

pub(crate) fn write_lockscreen_always_show(path: &Path, always: bool) -> io::Result<()> {
    let mut obj = fs::read_to_string(path)
        .ok()
        .and_then(|raw| serde_json::from_str::<serde_json::Map<String, Value>>(&raw).ok())
        .unwrap_or_default();
    obj.insert("showProfileAlways".to_string(), Value::Bool(always));
    let mut bytes = serde_json::to_vec_pretty(&Value::Object(obj))
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;
    bytes.push(b'\n');
    atomic_write_bytes(path, &bytes)
}

pub(crate) fn parse_gecos_display_name(gecos: &str) -> String {
    gecos.split(',').next().unwrap_or("").trim().to_string()
}

pub(crate) fn derive_initials(display_name: &str, username: &str) -> String {
    let source = if !display_name.trim().is_empty() {
        display_name.trim()
    } else {
        username.trim()
    };
    let words: Vec<&str> = source.split_whitespace().filter(|w| !w.is_empty()).collect();
    if words.len() >= 2 {
        let a = words[0].chars().next().unwrap_or('?');
        let b = words[words.len() - 1].chars().next().unwrap_or('?');
        format!("{}{}", a.to_uppercase(), b.to_uppercase())
    } else if let Some(w) = words.first() {
        let mut chars = w.chars();
        let a = chars.next().unwrap_or('?');
        format!("{}", a.to_uppercase())
    } else {
        "?".to_string()
    }
}

pub(crate) fn validate_display_name(raw: &str) -> Result<String, String> {
    let clean = raw.trim();
    if clean.len() > 128 {
        return Err("Display name must be at most 128 characters.".into());
    }
    if clean
        .chars()
        .any(|c| c.is_control() || matches!(c, ':' | ',' | '='))
    {
        return Err("Display name cannot contain control characters, ':', ',', or '='.".into());
    }
    Ok(clean.to_string())
}

pub(crate) fn validate_hostname(raw: &str) -> Result<String, String> {
    let clean = raw.trim();
    if clean.is_empty() || clean.len() > 63 {
        return Err("Hostname must be 1–63 characters long.".into());
    }
    if clean.starts_with('-') || clean.ends_with('-') {
        return Err("Hostname cannot start or end with a hyphen.".into());
    }
    if !clean.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-') {
        return Err("Hostname may only contain ASCII letters, digits, and hyphens.".into());
    }
    Ok(clean.to_string())
}

pub(crate) fn detect_autologin_in_text(raw: &str, username: &str) -> bool {
    let exact_eq = format!("--autologin={username}");
    raw.lines().any(|line| {
        let t = line.trim();
        if t.starts_with('#') || !t.contains("--autologin") {
            return false;
        }
        let tokens: Vec<&str> = t.split_whitespace().collect();
        tokens.iter().any(|tok| *tok == exact_eq)
            || tokens
                .windows(2)
                .any(|w| w[0] == "--autologin" && w[1] == username)
    })
}

fn read_passwd_entry_for_current_user() -> (String, u32, u32, String, String, String) {
    let uid = unsafe { libc::getuid() };
    let gid = unsafe { libc::getgid() };
    let fallback_user = env::var("USER").unwrap_or_else(|_| "user".to_string());
    let fallback_home = home_dir().to_string_lossy().to_string();
    let fallback_shell = env::var("SHELL").unwrap_or_else(|_| "/bin/sh".to_string());

    if let Ok(raw) = fs::read_to_string("/etc/passwd") {
        let uid_str = uid.to_string();
        for line in raw.lines() {
            let parts: Vec<&str> = line.split(':').collect();
            if parts.len() >= 7 && parts[2] == uid_str {
                let uname = parts[0].to_string();
                let parsed_gid = parts[3].parse::<u32>().unwrap_or(gid);
                let display = parse_gecos_display_name(parts[4]);
                let home = parts[5].to_string();
                let shell = parts[6].to_string();
                return (uname, uid, parsed_gid, display, home, shell);
            }
        }
    }
    (fallback_user, uid, gid, String::new(), fallback_home, fallback_shell)
}

fn probe_groups() -> Vec<String> {
    let (ok, out, _) = run_cmd_timeout("id", &["-Gn"], &[], Duration::from_secs(2));
    if !ok {
        return Vec::new();
    }
    out.split_whitespace().map(|s| s.to_string()).collect()
}

fn probe_hostname() -> String {
    let (ok, out, _) = run_cmd_timeout("hostnamectl", &["--static"], &[], Duration::from_secs(2));
    if ok && !out.trim().is_empty() {
        return out.trim().to_string();
    }
    fs::read_to_string("/etc/hostname")
        .ok()
        .map(|s| s.trim().to_string())
        .unwrap_or_default()
}

fn probe_avatar(home: &Path, username: &str) -> (String, u64) {
    let candidates = [
        home.join(".face"),
        home.join(".face.icon"),
        PathBuf::from("/var/lib/AccountsService/icons").join(username),
    ];
    for p in candidates {
        if let Ok(meta) = fs::metadata(&p) {
            if meta.is_file() && meta.len() > 0 {
                let mtime = meta
                    .modified()
                    .ok()
                    .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                    .map(|d| d.as_secs())
                    .unwrap_or(0);
                return (p.to_string_lossy().to_string(), mtime);
            }
        }
    }
    (String::new(), 0)
}

pub fn probe_user_state() -> UserState {
    let (username, uid, gid, display_name, home, shell) = read_passwd_entry_for_current_user();
    let groups = probe_groups();
    let is_sudoer = groups
        .iter()
        .any(|g| matches!(g.as_str(), "wheel" | "sudo" | "admin"));
    let hostname = probe_hostname();
    let autologin_tty1 = fs::read_to_string("/etc/systemd/system/getty@tty1.service.d/autologin.conf")
        .map(|raw| detect_autologin_in_text(&raw, &username))
        .unwrap_or(false);
    let (avatar_path, avatar_mtime) = probe_avatar(Path::new(&home), &username);
    let has_avatar = !avatar_path.is_empty();
    let initials = derive_initials(&display_name, &username);
    let priv_helper_installed = resolve_priv_helper().is_ok();
    let lockscreen_always_show_profile = read_lockscreen_always_show(&lockscreen_settings_path());

    UserState {
        ok: true,
        username,
        display_name,
        hostname,
        uid,
        gid,
        groups,
        is_sudoer,
        shell,
        home,
        autologin_tty1,
        avatar_path,
        avatar_mtime,
        has_avatar,
        initials,
        priv_helper_installed,
        lockscreen_always_show_profile,
    }
}

pub fn cmd_user_state() -> i32 {
    let state = probe_user_state();
    match serde_json::to_value(&state) {
        Ok(v) => emit(v, true),
        Err(e) => emit(json!({"ok": false, "error": format!("Serialization failed: {e}")}), false),
    }
}

fn try_accounts_dbus(uid: u32, method: &str, arg: &str) -> Result<(), String> {
    let obj_path = format!("/org/freedesktop/Accounts/User{uid}");
    let full_method = format!("org.freedesktop.Accounts.User.{method}");
    let (rc, _, err, timed_out) = run_cmd_timeout_full(
        "gdbus",
        &[
            "call",
            "--system",
            "--dest",
            "org.freedesktop.Accounts",
            "--object-path",
            &obj_path,
            "--method",
            &full_method,
            arg,
        ],
        &[],
        Duration::from_secs(15),
    );
    if rc == 0 && !timed_out {
        Ok(())
    } else {
        Err(err.trim().to_string())
    }
}

fn op_set_display_name(args: &[String]) -> i32 {
    let raw = args.first().map(|s| s.as_str()).unwrap_or("");
    let clean = match validate_display_name(raw) {
        Ok(s) => s,
        Err(e) => return emit(json!({"ok": false, "error": e}), false),
    };
    let st = probe_user_state();

    // Try AccountsService D-Bus first (native Polkit org.freedesktop.accounts).
    if try_accounts_dbus(st.uid, "SetRealName", &clean).is_ok() {
        let after = probe_user_state();
        return emit(
            json!({
                "ok": true,
                "state": after,
                "message": if clean.is_empty() { "Display name cleared." } else { "Display name updated." }
            }),
            true,
        );
    }

    // Fallback: root-owned hyprdeck-priv-helper via pkexec.
    let helper = match resolve_priv_helper() {
        Ok(p) => p.to_string_lossy().to_string(),
        Err(e) => return emit(json!({"ok": false, "error": e}), false),
    };
    let (rc, _, err, timed_out) = run_cmd_timeout_full(
        "pkexec",
        &[&helper, "set-gecos", &st.username, &clean],
        &[],
        Duration::from_secs(20),
    );
    if rc == 126 || rc == 127 {
        return emit(
            json!({"ok": false, "cancelled": true, "error": "Authorization cancelled."}),
            false,
        );
    }
    if rc != 0 || timed_out {
        let msg = if timed_out {
            "Privileged helper timed out.".to_string()
        } else if !err.trim().is_empty() {
            err.trim().to_string()
        } else {
            format!("Failed to update display name (rc={rc}).")
        };
        return emit(json!({"ok": false, "error": msg}), false);
    }
    let after = probe_user_state();
    emit(
        json!({
            "ok": true,
            "state": after,
            "message": if clean.is_empty() { "Display name cleared." } else { "Display name updated." }
        }),
        true,
    )
}

fn op_set_hostname(args: &[String]) -> i32 {
    let raw = args.first().map(|s| s.as_str()).unwrap_or("");
    let clean = match validate_hostname(raw) {
        Ok(h) => h,
        Err(e) => return emit(json!({"ok": false, "error": e}), false),
    };
    let (rc, _, err, timed_out) = run_cmd_timeout_full(
        "hostnamectl",
        &["set-hostname", &clean],
        &[],
        Duration::from_secs(20),
    );
    if rc != 0 || timed_out {
        let low = err.to_lowercase();
        let cancelled = low.contains("dismissed") || low.contains("not authorized");
        let msg = if timed_out {
            "hostnamectl timed out.".to_string()
        } else if cancelled {
            "Authorization cancelled.".to_string()
        } else if !err.trim().is_empty() {
            err.trim().to_string()
        } else {
            format!("Failed to update hostname (rc={rc}).")
        };
        return emit(json!({"ok": false, "cancelled": cancelled, "error": msg}), false);
    }
    let after = probe_user_state();
    emit(
        json!({
            "ok": true,
            "state": after,
            "message": format!("Hostname updated to {clean}.")
        }),
        true,
    )
}

fn op_set_avatar(args: &[String]) -> i32 {
    let Some(src_raw) = args.first().map(|s| s.trim()).filter(|s| !s.is_empty()) else {
        return emit(json!({"ok": false, "error": "Image path is required."}), false);
    };
    let src = match fs::canonicalize(src_raw) {
        Ok(p) if p.is_file() => p,
        _ => {
            return emit(
                json!({"ok": false, "error": format!("Image file not found: {src_raw}")}),
                false,
            );
        }
    };

    let st = probe_user_state();
    let home = PathBuf::from(&st.home);
    let tmp_dir = env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".cache/hyprdeck"));
    let _ = fs::create_dir_all(&tmp_dir);
    let nonce = std::time::SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp_png = tmp_dir.join(format!("hyprdeck-avatar-{}-{nonce}.png", std::process::id()));
    let src_frame = format!("{}[0]", src.to_string_lossy());
    let out_spec = format!("PNG32:{}", tmp_png.to_string_lossy());

    let magick_bin = if Path::new("/usr/bin/magick").exists() {
        "magick"
    } else {
        "convert"
    };
    let (ok, _, err) = run_cmd_timeout(
        magick_bin,
        &[
            &src_frame,
            "-auto-orient",
            "-thumbnail",
            "512x512^",
            "-gravity",
            "center",
            "-extent",
            "512x512",
            &out_spec,
        ],
        &[],
        Duration::from_secs(15),
    );
    if !ok || !tmp_png.is_file() {
        let _ = fs::remove_file(&tmp_png);
        let msg = if err.trim().is_empty() {
            "Failed to process image (ensure ImageMagick is installed and the file is a valid image).".to_string()
        } else {
            format!("Image processing failed: {}", err.trim())
        };
        return emit(json!({"ok": false, "error": msg}), false);
    }

    let bytes = match fs::read(&tmp_png) {
        Ok(b) => b,
        Err(e) => {
            let _ = fs::remove_file(&tmp_png);
            return emit(json!({"ok": false, "error": format!("Failed reading processed PNG: {e}")}), false);
        }
    };
    let _ = fs::remove_file(&tmp_png);

    let face_path = home.join(".face");
    let face_icon_path = home.join(".face.icon");
    if let Err(e) = atomic_write_bytes(&face_path, &bytes) {
        return emit(json!({"ok": false, "error": format!("Failed writing ~/.face: {e}")}), false);
    }
    let _ = fs::set_permissions(&face_path, fs::Permissions::from_mode(0o644));
    let _ = atomic_write_bytes(&face_icon_path, &bytes);
    let _ = fs::set_permissions(&face_icon_path, fs::Permissions::from_mode(0o644));

    // Best-effort sync to AccountsService for display managers (SDDM/GDM/greetd).
    let face_str = face_path.to_string_lossy().to_string();
    let synced_accounts = if try_accounts_dbus(st.uid, "SetIconFile", &face_str).is_ok() {
        true
    } else if let Ok(helper) = resolve_priv_helper() {
        let helper_s = helper.to_string_lossy().to_string();
        let (rc, _, _, to) = run_cmd_timeout_full(
            "pkexec",
            &[&helper_s, "set-avatar", &st.username, &face_str],
            &[],
            Duration::from_secs(20),
        );
        rc == 0 && !to
    } else {
        false
    };

    let after = probe_user_state();
    emit(
        json!({
            "ok": true,
            "state": after,
            "accounts_synced": synced_accounts,
            "message": if synced_accounts {
                "Profile picture updated and synced to system accounts."
            } else {
                "Profile picture updated (~/.face)."
            }
        }),
        true,
    )
}

fn op_remove_avatar() -> i32 {
    let st = probe_user_state();
    let home = PathBuf::from(&st.home);
    let _ = fs::remove_file(home.join(".face"));
    let _ = fs::remove_file(home.join(".face.icon"));

    let _ = try_accounts_dbus(st.uid, "SetIconFile", "");
    let sys_icon = PathBuf::from("/var/lib/AccountsService/icons").join(&st.username);
    if sys_icon.exists() {
        if let Ok(helper) = resolve_priv_helper() {
            let helper_s = helper.to_string_lossy().to_string();
            let _ = run_cmd_timeout_full(
                "pkexec",
                &[&helper_s, "remove-avatar", &st.username],
                &[],
                Duration::from_secs(20),
            );
        }
    }

    let after = probe_user_state();
    emit(
        json!({
            "ok": true,
            "state": after,
            "message": "Profile picture removed."
        }),
        true,
    )
}

fn op_set_password() -> i32 {
    let st = probe_user_state();
    let helper = match resolve_priv_helper() {
        Ok(p) => p.to_string_lossy().to_string(),
        Err(e) => return emit(json!({"ok": false, "error": e}), false),
    };

    let stdin = io::stdin();
    let mut lock = stdin.lock();
    let mut cur_line = String::new();
    let mut next_line = String::new();
    if let Err(e) = lock.read_line(&mut cur_line) {
        return emit(json!({"ok": false, "error": format!("Failed reading password input: {e}")}), false);
    }
    if let Err(e) = lock.read_line(&mut next_line) {
        return emit(json!({"ok": false, "error": format!("Failed reading password input: {e}")}), false);
    }
    let cur = cur_line.trim_end_matches(['\r', '\n']).to_string();
    let next = next_line.trim_end_matches(['\r', '\n']).to_string();
    if cur.is_empty() {
        return emit(json!({"ok": false, "error": "Current password is required."}), false);
    }
    if next.len() < 4 {
        return emit(json!({"ok": false, "error": "New password must be at least 4 characters."}), false);
    }

    let mut child = match Command::new("pkexec")
        .args([&helper, "passwd", &st.username])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => return emit(json!({"ok": false, "error": format!("Failed launching pkexec: {e}")}), false),
    };

    if let Some(mut stdin) = child.stdin.take() {
        let mut payload = format!("{cur}\n{next}\n").into_bytes();
        let _ = stdin.write_all(&payload);
        payload.fill(0);
    }

    let out = match child.wait_with_output() {
        Ok(o) => o,
        Err(e) => return emit(json!({"ok": false, "error": format!("Failed waiting for pkexec: {e}")}), false),
    };

    let rc = out.status.code().unwrap_or(1);
    if rc == 126 || rc == 127 {
        return emit(
            json!({"ok": false, "cancelled": true, "error": "Authorization cancelled."}),
            false,
        );
    }
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        let msg = err
            .trim()
            .strip_prefix("hyprdeck-priv-helper:")
            .map(|s| s.trim())
            .unwrap_or_else(|| err.trim());
        let final_msg = if msg.is_empty() {
            "Failed to change password."
        } else {
            msg
        };
        return emit(json!({"ok": false, "error": final_msg}), false);
    }

    emit(
        json!({
            "ok": true,
            "message": "Login & sudo password updated."
        }),
        true,
    )
}

fn op_set_lockscreen_profile(args: &[String]) -> i32 {
    let mode = args.first().map(|s| s.trim().to_lowercase()).unwrap_or_default();
    let always = match mode.as_str() {
        "always" | "true" | "1" => true,
        "typing" | "false" | "0" => false,
        other => {
            return emit(
                json!({"ok": false, "error": format!("Expected 'always' or 'typing', got '{other}'.")}),
                false,
            );
        }
    };
    if let Err(e) = write_lockscreen_always_show(&lockscreen_settings_path(), always) {
        return emit(
            json!({"ok": false, "error": format!("Failed saving lockscreen setting: {e}")}),
            false,
        );
    }
    let after = probe_user_state();
    emit(
        json!({
            "ok": true,
            "state": after,
            "message": if always {
                "Lockscreen will always show your avatar & name."
            } else {
                "Lockscreen will reveal your avatar & name when typing."
            }
        }),
        true,
    )
}

pub fn cmd_user(args: &[String]) -> i32 {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("state");
    match sub {
        "state" => cmd_user_state(),
        "set-display-name" => op_set_display_name(&args[1..]),
        "set-hostname" => op_set_hostname(&args[1..]),
        "set-avatar" => op_set_avatar(&args[1..]),
        "remove-avatar" => op_remove_avatar(),
        "set-password" => op_set_password(),
        "set-lockscreen-profile" => op_set_lockscreen_profile(&args[1..]),
        _ => {
            eprintln!("Usage: hyprdeck-qs-helper user <state|set-display-name|set-hostname|set-avatar|remove-avatar|set-password|set-lockscreen-profile> ...");
            2
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_display_names_and_hostnames() {
        assert_eq!(validate_display_name("  Alex Rivera  ").unwrap(), "Alex Rivera");
        assert_eq!(validate_display_name("").unwrap(), "");
        assert!(validate_display_name("Bad:Name").is_err());
        assert!(validate_display_name("Bad,Name").is_err());

        assert_eq!(validate_hostname("arch-del").unwrap(), "arch-del");
        assert!(validate_hostname("-bad").is_err());
        assert!(validate_hostname("bad-").is_err());
        assert!(validate_hostname("bad host").is_err());
        assert!(validate_hostname("").is_err());
    }

    #[test]
    fn derives_initials_gecos_and_autologin() {
        assert_eq!(parse_gecos_display_name("Alex Rivera,101,,"), "Alex Rivera");
        assert_eq!(parse_gecos_display_name(""), "");
        assert_eq!(derive_initials("Alex Rivera", "delata"), "AR");
        assert_eq!(derive_initials("Delata", "delata"), "D");
        assert_eq!(derive_initials("", "delata"), "D");

        let conf = "[Service]\nExecStart=-/usr/bin/agetty --autologin delata - $TERM\n";
        assert!(detect_autologin_in_text(conf, "delata"));
        assert!(!detect_autologin_in_text(conf, "del"));
        assert!(!detect_autologin_in_text(conf, "other"));
        let conf_eq = "[Service]\nExecStart=-/usr/bin/agetty --autologin=delata - $TERM\n";
        assert!(detect_autologin_in_text(conf_eq, "delata"));
        assert!(!detect_autologin_in_text(conf_eq, "del"));
    }

    #[test]
    fn roundtrips_lockscreen_profile_setting() {
        let dir = env::temp_dir().join(format!("hyprdeck_user_test_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("lockscreen-settings.json");

        assert!(!read_lockscreen_always_show(&path));
        write_lockscreen_always_show(&path, true).unwrap();
        assert!(read_lockscreen_always_show(&path));
        write_lockscreen_always_show(&path, false).unwrap();
        assert!(!read_lockscreen_always_show(&path));

        let _ = fs::remove_dir_all(&dir);
    }
}
