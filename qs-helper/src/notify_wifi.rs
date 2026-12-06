use serde_json::Value;
use std::fs;
use std::io::{self, Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

pub fn cmd_focus_window(args: &[String]) -> i32 {
    let app = args.first().map(|s| s.to_lowercase()).unwrap_or_default();
    let desk = args.get(1).map(|s| s.to_lowercase()).unwrap_or_default();
    if app.is_empty() && desk.is_empty() {
        return 0;
    }

    let Ok(out) = Command::new("hyprctl").args(["clients", "-j"]).output() else {
        return 0;
    };
    if !out.status.success() {
        return 0;
    }
    let Ok(Value::Array(clients)) = serde_json::from_slice::<Value>(&out.stdout) else {
        return 0;
    };

    let mut best: Option<String> = None;
    for c in clients {
        let cls = c
            .get("class")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_lowercase();
        let icls = c
            .get("initialClass")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_lowercase();
        let ttl = c
            .get("title")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_lowercase();

        let desk_hit = !desk.is_empty() && (desk == cls || desk == icls || cls.contains(&desk));
        let app_hit = !app.is_empty()
            && (app == cls || app == icls || cls.contains(&app) || ttl.contains(&app));

        if desk_hit || app_hit {
            if let Some(addr) = c.get("address").and_then(|v| v.as_str()) {
                best = Some(addr.to_string());
                break;
            }
        }
    }

    if let Some(addr) = best {
        let _ = Command::new("hyprctl")
            .args(["dispatch", "focuswindow", &format!("address:{addr}")])
            .status();
    }
    0
}

struct TempDirGuard(PathBuf);

impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub fn cmd_wifi_connect(args: &[String]) -> i32 {
    let Some(ssid) = args.first() else {
        eprintln!("Usage: hyprdeck-qs-helper wifi connect <ssid>");
        return 2;
    };

    let mut pw = String::new();
    let _ = io::stdin().read_to_string(&mut pw);
    if pw.ends_with('\n') {
        pw.pop();
    }
    if pw.ends_with('\r') {
        pw.pop();
    }

    let mut argv: Vec<String> = vec![
        "device".to_string(),
        "wifi".to_string(),
        "connect".to_string(),
        ssid.clone(),
    ];

    let mut _guard: Option<TempDirGuard> = None;
    if !pw.is_empty() {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let tmp_dir = std::env::temp_dir().join(format!("qs_nm_{}_{}", std::process::id(), nanos));
        if let Err(err) = fs::create_dir_all(&tmp_dir) {
            eprintln!("Failed creating temp dir: {err}");
            return 1;
        }
        let _ = fs::set_permissions(&tmp_dir, fs::Permissions::from_mode(0o700));
        let guard = TempDirGuard(tmp_dir.clone());
        let pw_path = tmp_dir.join("passwd");
        match fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&pw_path)
        {
            Ok(mut f) => {
                if let Err(err) = f.write_all(format!("802-11-wireless-security.psk:{pw}\n").as_bytes()) {
                    eprintln!("Failed writing passwd-file: {err}");
                    return 1;
                }
            }
            Err(err) => {
                eprintln!("Failed opening passwd-file: {err}");
                return 1;
            }
        }
        argv.push("passwd-file".to_string());
        argv.push(pw_path.to_string_lossy().to_string());
        _guard = Some(guard);
    }

    match Command::new("nmcli")
        .args(&argv)
        .stdin(Stdio::null())
        .status()
    {
        Ok(st) => st.code().unwrap_or(1),
        Err(err) => {
            eprintln!("Failed executing nmcli: {err}");
            1
        }
    }
}
