//! Schema v1 data structures matching `shared/schemas/bindings.schema.json`.

use crate::discovery::{Diagnostic, EnvironmentInfo, FileRecord};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

pub const VALID_CATEGORIES: &[&str] = &[
    "Apps",
    "Windows",
    "Workspaces",
    "Media & Hardware",
    "System",
    "Mouse",
    "Other",
];

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ToolInfo {
    pub name: String,
    pub version: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DispatcherInfo {
    pub path: String,
    pub args: Vec<Value>,
    pub arg_summary: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub callback_line: Option<usize>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EffectiveDescription {
    pub text: String,
    pub source: String,
    pub generic: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TraceFrame {
    pub file: String,
    pub line: usize,
    pub what: String,
    pub istailcall: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct BindRecord {
    pub id: String,
    pub language: String,
    pub bind_type: String,
    pub declared_via: Option<String>,
    pub modifiers: Vec<String>,
    pub modifiers_raw: String,
    pub modmask: i64,
    pub key: String,
    pub key_kind: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub key_raw: Option<String>,
    pub keys_raw: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub args_raw: Option<String>,
    pub flags: BTreeMap<String, bool>,
    pub flags_extra: BTreeMap<String, Value>,
    pub description: Option<String>,
    pub description_effective: EffectiveDescription,
    pub category: String,
    pub category_source: String,
    pub conflict_ids: Vec<String>,
    pub dispatcher: DispatcherInfo,
    pub submap: String,
    pub source_file: String,
    pub source_line: usize,
    pub original_line: String,
    pub original_line_number: usize,
    pub generated: bool,
    pub occurrence: usize,
    pub occurrences_at_site: usize,
    pub trace: Vec<TraceFrame>,
    pub parse_status: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UnbindRecord {
    pub modifiers: Vec<String>,
    pub modifiers_raw: String,
    pub modmask: i64,
    pub key: String,
    pub key_raw: String,
    pub submap: String,
    pub source_file: String,
    pub source_line: usize,
    pub original_line: String,
    pub parse_status: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DisabledBindRecord {
    pub id: String,
    pub file: String,
    pub line: usize,
    pub original_text: String,
    pub key_hint: String,
    pub description_hint: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConflictSource {
    pub file: String,
    pub line: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConflictRecord {
    pub id: String,
    pub kind: String,
    pub severity: String,
    pub submap: String,
    pub modifiers: Vec<String>,
    pub key: String,
    pub bind_ids: Vec<String>,
    pub sources: Vec<ConflictSource>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SandboxStats {
    pub instructions_used: u64,
    pub instruction_limit: u64,
    pub elapsed_ms: f64,
    pub cpu_limit_s: f64,
    pub wall_timeout_s: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct SidecarStats {
    pub path: Option<String>,
    pub loaded: bool,
    pub overrides: usize,
    pub matched: usize,
    pub unmatched: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct ConflictStats {
    pub total: usize,
    pub duplicate: usize,
    pub multiple_actions: usize,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StatsRecord {
    pub total_binds: usize,
    pub disabled_binds: usize,
    pub by_type: BTreeMap<String, usize>,
    pub by_dispatcher_path: BTreeMap<String, usize>,
    pub flag_counts: BTreeMap<String, usize>,
    pub by_modmask: BTreeMap<String, usize>,
    pub generated_binds: usize,
    pub partial: usize,
    pub unsupported: usize,
    pub unresolved: usize,
    pub ignored_calls: BTreeMap<String, i64>,
    pub ignored_keywords: BTreeMap<String, i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sandbox: Option<SandboxStats>,
    pub sidecar: SidecarStats,
    pub conflicts: ConflictStats,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ScanDocument {
    pub schema_version: u32,
    pub tool: ToolInfo,
    pub generated_at: String,
    pub environment: EnvironmentInfo,
    pub files: Vec<FileRecord>,
    pub binds: Vec<BindRecord>,
    pub unbinds: Vec<UnbindRecord>,
    pub diagnostics: Vec<Diagnostic>,
    pub stats: StatsRecord,
    pub complete: bool,
    pub conflicts: Vec<ConflictRecord>,
    pub disabled_binds: Vec<DisabledBindRecord>,
}

pub fn default_flags() -> BTreeMap<String, bool> {
    let mut m = BTreeMap::new();
    for k in [
        "ignore_mods",
        "locked",
        "long_press",
        "mouse",
        "non_consuming",
        "release",
        "repeating",
        "transparent",
    ] {
        m.insert(k.to_string(), false);
    }
    m
}
