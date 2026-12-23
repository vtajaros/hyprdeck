use crate::util::{atomic_write_bytes, hex_lower};
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha1::{Digest, Sha1};
use std::collections::HashSet;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::Path;
use std::sync::OnceLock;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const UA: &str = "QuickshellMedia/1.0";
const MAX_JSON_BYTES: usize = 1024 * 1024;
const MAX_IMAGE_BYTES: usize = 10 * 1024 * 1024;
const MIN_PBI_ART_DIM: u32 = 100;

fn image_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    // PNG: 8-byte signature + length (4) + "IHDR" (4) + width (4 BE) + height (4 BE)
    if bytes.len() >= 24 && &bytes[0..8] == b"\x89PNG\r\n\x1a\n" && &bytes[12..16] == b"IHDR" {
        let w = u32::from_be_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
        let h = u32::from_be_bytes([bytes[20], bytes[21], bytes[22], bytes[23]]);
        return Some((w, h));
    }
    // JPEG: SOI (FF D8), scan markers for SOF0..SOF3/SOF5..SOF7/SOF9..SOF11/SOF13..SOF15
    if bytes.len() >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8 {
        let mut i = 2usize;
        while i + 3 < bytes.len() {
            if bytes[i] != 0xFF {
                i += 1;
                continue;
            }
            let marker = bytes[i + 1];
            i += 2;
            if marker == 0xD9 || marker == 0xDA {
                break;
            }
            if marker == 0x00 || marker == 0xFF || marker == 0x01 || (0xD0..=0xD7).contains(&marker) {
                continue;
            }
            if i + 1 >= bytes.len() {
                break;
            }
            let seg_len = u16::from_be_bytes([bytes[i], bytes[i + 1]]) as usize;
            if matches!(marker, 0xC0..=0xC3 | 0xC5..=0xC7 | 0xC9..=0xCB | 0xCD..=0xCF) {
                if i + 6 < bytes.len() {
                    let h = u16::from_be_bytes([bytes[i + 3], bytes[i + 4]]) as u32;
                    let w = u16::from_be_bytes([bytes[i + 5], bytes[i + 6]]) as u32;
                    return Some((w, h));
                }
                break;
            }
            if seg_len < 2 {
                break;
            }
            i += seg_len;
        }
    }
    None
}

fn is_valid_pbi_artwork(bytes: &[u8]) -> bool {
    if bytes.len() <= 500 {
        return false;
    }
    if let Some((w, h)) = image_dimensions(bytes) {
        return w >= MIN_PBI_ART_DIM && h >= MIN_PBI_ART_DIM;
    }
    true
}

const VARIANT_WORDS: &[&str] = &[
    "remix",
    "live",
    "acoustic",
    "karaoke",
    "instrumental",
    "tribute",
];
const COMPILATION_WORDS: &[&str] = &["greatest hits", "greatest hitz", "best of", "anthology"];

fn re_norm() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"[^a-z0-9]+").unwrap())
}

fn re_primary_artist() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?i)\s*(?:,|feat\.?|ft\.?|&| x )\s*").unwrap())
}

fn re_parens() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"\s*[\(\[].*?[\)\]]").unwrap())
}

fn re_suffix() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?i)\s+-\s+(?:(?:\d{4}\s+)?remaster(?:ed)?(?:\s+\d{4})?(?:\s+version)?|single\s+version|album\s+version|radio\s+edit|bonus\s+track|acoustic(?:\s+version)?|live(?:\s+version)?|mono|stereo|explicit|clean|demo|(?:feat\.?|ft\.?)\s+.*)$",
        )
        .unwrap()
    })
}

pub fn norm(s: &str) -> String {
    re_norm()
        .replace_all(&s.to_lowercase(), " ")
        .trim()
        .to_string()
}

pub fn primary_artist(artist: &str) -> String {
    let s = artist.trim();
    re_primary_artist()
        .splitn(s, 2)
        .next()
        .unwrap_or("")
        .trim()
        .to_string()
}

pub fn strip_parens(s: &str) -> String {
    re_parens().replace_all(s, "").trim().to_string()
}

pub fn strip_track_suffixes(s: &str) -> String {
    let stripped = strip_parens(s);
    re_suffix().replace(&stripped, "").trim().to_string()
}

pub fn title_match_bonus(wanted_norm: &str, cand_norm: &str, wanted_raw: &str) -> i32 {
    if wanted_norm.is_empty() || cand_norm.is_empty() {
        return 0;
    }
    let mut score = 0;
    let raw_norm = norm(&strip_parens(wanted_raw));
    if !raw_norm.is_empty() && cand_norm == raw_norm {
        score += 14;
    } else if cand_norm == wanted_norm {
        score += 10;
    } else if cand_norm.contains(wanted_norm) {
        score += 4;
    }
    let wanted_lower = wanted_raw.to_lowercase();
    for word in VARIANT_WORDS {
        if cand_norm.contains(word) && !wanted_lower.contains(word) {
            score -= 6;
        }
    }
    score
}

pub fn album_penalty(album_norm: &str, wanted_album_norm: &str) -> i32 {
    if !wanted_album_norm.is_empty() || album_norm.is_empty() {
        return 0;
    }
    for word in COMPILATION_WORDS {
        if album_norm.contains(word) {
            return -2;
        }
    }
    0
}

pub fn artist_matches(candidate: &str, wanted_full: &str, wanted_primary: &str) -> bool {
    let c = norm(candidate);
    if c.is_empty() {
        return false;
    }
    let wf = norm(wanted_full);
    let wp = norm(wanted_primary);
    if !wp.is_empty() && (c == wp || c.contains(&wp) || wp.contains(&c)) {
        return true;
    }
    if !wf.is_empty() && (c == wf || c.contains(&wf)) {
        return true;
    }
    false
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct CachedMeta {
    #[serde(default)]
    album: String,
    #[serde(default)]
    duration: i64,
}

fn meta_cache_path(cache_path: &str) -> String {
    if cache_path.is_empty() {
        String::new()
    } else {
        format!("{cache_path}.meta.json")
    }
}

fn load_cached_meta(cache_path: &str) -> CachedMeta {
    let mp = meta_cache_path(cache_path);
    if mp.is_empty() {
        return CachedMeta::default();
    }
    let Ok(raw) = fs::read_to_string(&mp) else {
        return CachedMeta::default();
    };
    let Ok(mut m) = serde_json::from_str::<CachedMeta>(&raw) else {
        return CachedMeta::default();
    };
    m.album = m.album.trim().to_string();
    m
}

fn save_cached_meta(cache_path: &str, found_album: &str, duration: i64) {
    let mp = meta_cache_path(cache_path);
    if mp.is_empty() || (found_album.is_empty() && duration <= 0) {
        return;
    }
    if let Ok(bytes) = serde_json::to_vec(&json!({ "album": found_album, "duration": duration })) {
        let _ = atomic_write_bytes(Path::new(&mp), &bytes);
    }
}

async fn fetch_json(client: &reqwest::Client, url: &str) -> Option<Value> {
    if !url.starts_with("https://") {
        return None;
    }
    let resp = client.get(url).send().await.ok()?;
    if !resp.status().is_success() {
        return None;
    }
    let bytes = resp.bytes().await.ok()?;
    if bytes.len() > MAX_JSON_BYTES {
        return None;
    }
    serde_json::from_slice(&bytes).ok()
}

async fn search_deezer_albums(
    client: &reqwest::Client,
    artist: &str,
    p_artist: &str,
    album: &str,
    clean_album: &str,
    al_norm: &str,
) -> (String, String, i64) {
    let mut seen = HashSet::new();
    for term in [album, clean_album] {
        if term.is_empty() || !seen.insert(term) {
            continue;
        }
        let Ok(url) = reqwest::Url::parse_with_params(
            "https://api.deezer.com/search/album",
            &[("q", format!("{p_artist} {term}")), ("limit", "8".to_string())],
        ) else {
            continue;
        };
        let Some(data) = fetch_json(client, url.as_str()).await else {
            continue;
        };
        let Some(items) = data.get("data").and_then(|v| v.as_array()) else {
            continue;
        };
        let mut best: (i32, String, String) = (-1, String::new(), String::new());
        for item in items {
            let item_artist = item
                .pointer("/artist/name")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            if !artist_matches(item_artist, artist, p_artist) {
                continue;
            }
            let alb_title = item
                .get("title")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            let ial = norm(&alb_title);
            let mut score = 10;
            if !al_norm.is_empty() && ial == al_norm {
                score += 8;
            } else if !al_norm.is_empty() && (ial.contains(al_norm) || al_norm.contains(&ial)) {
                score += 5;
            }
            let cover = item
                .get("cover_big")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .or_else(|| {
                    item.get("cover_medium")
                        .and_then(|v| v.as_str())
                        .filter(|s| !s.is_empty())
                })
                .unwrap_or("");
            if !cover.is_empty() && score > best.0 {
                best = (score, cover.to_string(), alb_title);
            }
        }
        if !best.1.is_empty() {
            return (best.1, best.2, 0);
        }
    }
    (String::new(), String::new(), 0)
}

async fn search_deezer_tracks(
    client: &reqwest::Client,
    artist: &str,
    p_artist: &str,
    al_norm: &str,
    title: &str,
    clean_title: &str,
    t_norm: &str,
) -> (String, String, i64) {
    let stripped_parens = strip_parens(title);
    let mut seen = HashSet::new();
    for t_term in [title, stripped_parens.as_str(), clean_title] {
        if t_term.is_empty() || !seen.insert(t_term.to_string()) {
            continue;
        }
        let Ok(url) = reqwest::Url::parse_with_params(
            "https://api.deezer.com/search",
            &[("q", format!("{p_artist} {t_term}")), ("limit", "8".to_string())],
        ) else {
            continue;
        };
        let Some(data) = fetch_json(client, url.as_str()).await else {
            continue;
        };
        let Some(items) = data.get("data").and_then(|v| v.as_array()) else {
            continue;
        };
        let mut best: (i32, String, String, i64) = (-999, String::new(), String::new(), 0);
        for item in items {
            let item_artist = item
                .pointer("/artist/name")
                .and_then(|v| v.as_str())
                .unwrap_or("");
            if !artist_matches(item_artist, artist, p_artist) {
                continue;
            }
            let it = norm(item.get("title").and_then(|v| v.as_str()).unwrap_or(""));
            let alb_obj = item.get("album").and_then(|v| v.as_object());
            let alb_title = alb_obj
                .and_then(|o| o.get("title"))
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            let ial = norm(&alb_title);
            let mut score = 10 + title_match_bonus(t_norm, &it, title) + album_penalty(&ial, al_norm);
            if !al_norm.is_empty() && (ial == al_norm || ial.contains(al_norm)) {
                score += 6;
            }
            let cover = alb_obj
                .and_then(|o| o.get("cover_big").and_then(|v| v.as_str()).filter(|s| !s.is_empty()))
                .or_else(|| {
                    alb_obj.and_then(|o| o.get("cover_medium").and_then(|v| v.as_str()).filter(|s| !s.is_empty()))
                })
                .unwrap_or("");
            let dur = item.get("duration").and_then(|v| v.as_i64()).unwrap_or(0);
            if (!cover.is_empty() || dur > 0) && score > best.0 {
                best = (score, cover.to_string(), alb_title, dur);
            }
        }
        if !best.1.is_empty() || best.3 > 0 {
            return (best.1, best.2, best.3);
        }
    }
    (String::new(), String::new(), 0)
}

async fn search_deezer(
    client: &reqwest::Client,
    artist: &str,
    album: &str,
    title: &str,
    prefer_track: bool,
) -> (String, String, i64) {
    let p_artist = primary_artist(artist);
    let clean_album = strip_parens(album);
    let clean_title = strip_track_suffixes(title);
    let al_norm = norm(&clean_album);
    let t_norm = norm(&clean_title);

    if !prefer_track && !album.is_empty() {
        let res = search_deezer_albums(client, artist, &p_artist, album, &clean_album, &al_norm).await;
        if !res.0.is_empty() {
            return res;
        }
    }

    let res = search_deezer_tracks(client, artist, &p_artist, &al_norm, title, &clean_title, &t_norm).await;
    if !res.0.is_empty() || res.2 > 0 {
        return res;
    }

    if !album.is_empty() {
        return search_deezer_albums(client, artist, &p_artist, album, &clean_album, &al_norm).await;
    }
    (String::new(), String::new(), 0)
}

async fn search_itunes(
    client: &reqwest::Client,
    artist: &str,
    album: &str,
    title: &str,
    prefer_track: bool,
) -> (String, String, i64) {
    let p_artist = primary_artist(artist);
    let clean_album = strip_parens(album);
    let clean_title = strip_track_suffixes(title);
    let al_norm = norm(&clean_album);
    let t_norm = norm(&clean_title);

    let mut queries: Vec<(&str, String)> = Vec::new();
    if !prefer_track && !p_artist.is_empty() && !clean_album.is_empty() {
        queries.push(("album", format!("{p_artist} {clean_album}")));
    }
    if !p_artist.is_empty() && !clean_title.is_empty() {
        queries.push(("song", format!("{p_artist} {clean_title}")));
    }
    if prefer_track && !p_artist.is_empty() && !clean_album.is_empty() {
        queries.push(("album", format!("{p_artist} {clean_album}")));
    }

    for (entity, term) in queries {
        let Ok(url) = reqwest::Url::parse_with_params(
            "https://itunes.apple.com/search",
            &[
                ("term", term),
                ("media", "music".to_string()),
                ("entity", entity.to_string()),
                ("limit", "10".to_string()),
            ],
        ) else {
            continue;
        };
        let Some(data) = fetch_json(client, url.as_str()).await else {
            continue;
        };
        let Some(results) = data.get("results").and_then(|v| v.as_array()) else {
            continue;
        };
        let mut best: (i32, String, String, i64) = (-999, String::new(), String::new(), 0);
        for item in results {
            let item_artist = item.get("artistName").and_then(|v| v.as_str()).unwrap_or("");
            if !artist_matches(item_artist, artist, &p_artist) {
                continue;
            }
            let alb_title = item
                .get("collectionName")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_string();
            let ial = norm(&alb_title);
            let it = norm(item.get("trackName").and_then(|v| v.as_str()).unwrap_or(""));
            let mut score = 10 + title_match_bonus(&t_norm, &it, title) + album_penalty(&ial, &al_norm);
            if !al_norm.is_empty() && (ial == al_norm || ial.contains(&al_norm)) {
                score += 6;
            }
            let art = item.get("artworkUrl100").and_then(|v| v.as_str()).unwrap_or("");
            let art_url = if !art.is_empty() {
                art.replace("100x100bb", "600x600bb")
            } else {
                String::new()
            };
            let dur_ms = item.get("trackTimeMillis").and_then(|v| v.as_i64()).unwrap_or(0);
            let dur = if dur_ms > 0 { ((dur_ms as f64) / 1000.0).round() as i64 } else { 0 };
            if (!art_url.is_empty() || dur > 0) && score > best.0 {
                best = (score, art_url, alb_title, dur);
            }
        }
        if !best.1.is_empty() || best.3 > 0 {
            return (best.1, best.2, best.3);
        }
    }
    (String::new(), String::new(), 0)
}

async fn lookup_catalog(
    client: &reqwest::Client,
    artist: &str,
    album: &str,
    title: &str,
    prefer_track: bool,
) -> (String, String, i64) {
    let (mut art_url, mut found_album, mut duration) =
        search_deezer(client, artist, album, title, prefer_track).await;
    if art_url.is_empty() && found_album.is_empty() && duration <= 0 {
        return search_itunes(client, artist, album, title, prefer_track).await;
    }
    if prefer_track && duration <= 0 {
        let (it_art, it_album, it_dur) = search_itunes(client, artist, album, title, true).await;
        if it_dur > 0 {
            duration = it_dur;
        }
        if found_album.is_empty() && !it_album.is_empty() {
            found_album = it_album;
        }
        if art_url.is_empty() && !it_art.is_empty() {
            art_url = it_art;
        }
    }
    (art_url, found_album, duration)
}

async fn download_image(client: &reqwest::Client, url: &str, cache_path: &str) -> bool {
    if url.is_empty() || cache_path.is_empty() || !url.starts_with("https://") {
        return false;
    }
    let Ok(resp) = client.get(url).timeout(Duration::from_secs(8)).send().await else {
        return false;
    };
    if !resp.status().is_success() {
        return false;
    }
    let Ok(bytes) = resp.bytes().await else {
        return false;
    };
    if bytes.len() < 1000 || bytes.len() > MAX_IMAGE_BYTES {
        return false;
    }
    atomic_write_bytes(Path::new(cache_path), &bytes).is_ok()
}

fn emit_meta(found_album: &str, duration: i64) {
    if !found_album.is_empty() || duration > 0 {
        println!(
            "META|{}",
            json!({ "album": found_album, "duration": duration })
        );
    }
}

pub async fn cmd_fetch_art(args: &[String]) -> i32 {
    if args.len() < 8 {
        println!("MISS|");
        return 0;
    }

    let artist = &args[0];
    let album = &args[1];
    let title = &args[2];
    let cache_path = &args[3];
    let pbi_path = &args[4];
    let prev_sha1 = &args[5];
    let same_album = args[6] == "1";
    let pos_sec = args[7].parse::<f64>().unwrap_or(-1.0);
    let need_meta = args.get(8).map(|s| s == "1").unwrap_or(false);

    let mut pbi_fresh_sha1 = String::new();
    if !pbi_path.is_empty() && Path::new(pbi_path).is_file() {
        if let Ok(raw_bytes) = fs::read(pbi_path) {
            if is_valid_pbi_artwork(&raw_bytes) {
                let sha1 = hex_lower(&Sha1::digest(&raw_bytes));
                let now_sec = SystemTime::now()
                    .duration_since(UNIX_EPOCH)
                    .map(|d| d.as_secs_f64())
                    .unwrap_or(0.0);
                let mtime_sec = fs::metadata(pbi_path)
                    .map(|m| (m.mtime() as f64) + (m.mtime_nsec() as f64) / 1e9)
                    .unwrap_or(now_sec);
                let age = now_sec - mtime_sec;
                let unchanged_across_albums = !same_album && !prev_sha1.is_empty() && sha1 == *prev_sha1;
                let too_old_for_track = pos_sec >= 0.0 && age > (pos_sec + 45.0).max(90.0);
                if !unchanged_across_albums && !too_old_for_track {
                    pbi_fresh_sha1 = sha1;
                }
            }
        }
    }

    if !pbi_fresh_sha1.is_empty() && !need_meta {
        println!("FRESH|{pbi_fresh_sha1}");
        return 0;
    }

    let has_cached_art = !cache_path.is_empty()
        && fs::metadata(cache_path)
            .map(|m| m.is_file() && m.len() > 1000)
            .unwrap_or(false);
    let cached_meta = if need_meta {
        load_cached_meta(cache_path)
    } else {
        CachedMeta::default()
    };
    let meta_satisfied = !need_meta
        || ((!album.is_empty() || !cached_meta.album.is_empty()) && cached_meta.duration > 0);

    if !pbi_fresh_sha1.is_empty() && meta_satisfied {
        println!("FRESH|{pbi_fresh_sha1}");
        emit_meta(&cached_meta.album, cached_meta.duration);
        return 0;
    }

    if pbi_fresh_sha1.is_empty() && has_cached_art && meta_satisfied {
        println!("WEB|{cache_path}");
        if need_meta {
            emit_meta(&cached_meta.album, cached_meta.duration);
        }
        return 0;
    }

    if artist.is_empty() || (album.is_empty() && title.is_empty()) {
        if pbi_fresh_sha1.is_empty() {
            println!("MISS|");
        } else {
            println!("FRESH|{pbi_fresh_sha1}");
        }
        return 0;
    }

    let Ok(client) = reqwest::Client::builder()
        .timeout(Duration::from_secs(5))
        .user_agent(UA)
        .build()
    else {
        println!("MISS|");
        return 0;
    };

    let (art_url, found_album, duration) =
        lookup_catalog(&client, artist, album, title, need_meta || album.is_empty()).await;
    if !found_album.is_empty() || duration > 0 {
        save_cached_meta(cache_path, &found_album, duration);
    }

    if !pbi_fresh_sha1.is_empty() {
        println!("FRESH|{pbi_fresh_sha1}");
        emit_meta(&found_album, duration);
        return 0;
    }

    if has_cached_art {
        println!("WEB|{cache_path}");
        emit_meta(&found_album, duration);
        return 0;
    }

    if !art_url.is_empty() && download_image(&client, &art_url, cache_path).await {
        println!("WEB|{cache_path}");
        emit_meta(&found_album, duration);
        return 0;
    }

    println!("MISS|");
    emit_meta(&found_album, duration);
    0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalization_and_scoring_parity() {
        assert_eq!(norm("Daft Punk! (2021)"), "daft punk 2021");
        assert_eq!(primary_artist("Linkin Park feat. Jay-Z"), "Linkin Park");
        assert_eq!(strip_parens("Numb (Live) [Bonus]"), "Numb");
        assert_eq!(
            strip_track_suffixes("In the End - 2020 Remastered Version"),
            "In the End"
        );
        assert!(artist_matches("Daft Punk", "Daft Punk, Pharrell", "Daft Punk"));
        assert!(!artist_matches("Someone Else", "Daft Punk", "Daft Punk"));
        assert_eq!(title_match_bonus("numb", "numb", "Numb"), 14);
        assert_eq!(title_match_bonus("numb", "numb remix", "Numb"), -2);
        assert_eq!(album_penalty("greatest hits", ""), -2);
        assert_eq!(album_penalty("greatest hits", "greatest hits"), 0);
    }

    fn make_png(w: u32, h: u32, total_len: usize) -> Vec<u8> {
        let mut buf = vec![0u8; total_len.max(24)];
        buf[0..8].copy_from_slice(b"\x89PNG\r\n\x1a\n");
        buf[12..16].copy_from_slice(b"IHDR");
        buf[16..20].copy_from_slice(&w.to_be_bytes());
        buf[20..24].copy_from_slice(&h.to_be_bytes());
        buf
    }

    #[test]
    fn rejects_small_pbi_favicons() {
        assert!(!is_valid_pbi_artwork(&make_png(32, 32, 1621)));
        assert!(!is_valid_pbi_artwork(&make_png(64, 64, 4096)));
        assert!(!is_valid_pbi_artwork(&make_png(300, 300, 400)));
        assert!(is_valid_pbi_artwork(&make_png(300, 300, 12000)));
        assert!(is_valid_pbi_artwork(&make_png(640, 640, 50000)));

        // JPEG SOF0 32x32 rejected, 500x500 accepted
        let mut small_jpg = vec![0u8; 1024];
        small_jpg[0..11].copy_from_slice(&[0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x00, 0x20, 0x00, 0x20]);
        assert!(!is_valid_pbi_artwork(&small_jpg));

        let mut big_jpg = vec![0u8; 1024];
        big_jpg[0..11].copy_from_slice(&[0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x01, 0xF4, 0x01, 0xF4]);
        assert!(is_valid_pbi_artwork(&big_jpg));
    }
}
