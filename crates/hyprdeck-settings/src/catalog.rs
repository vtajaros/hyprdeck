//! Declarative catalog of Hyprland appearance, desktop, and input options.

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::OnceLock;

const CATALOG_JSON: &str = include_str!("../data/catalog.json");

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OptionSpec {
    pub id: String,
    pub section: String,
    pub group: String,
    pub label: String,
    pub description: String,
    #[serde(rename = "type")]
    pub opt_type: String,
    pub hyprland_path: String,
    pub getoption_name: String,
    #[serde(default)]
    pub min: Option<f64>,
    #[serde(default)]
    pub max: Option<f64>,
    #[serde(default)]
    pub step: Option<f64>,
    #[serde(default)]
    pub enum_values: Vec<String>,
    #[serde(default)]
    pub risky: bool,
}

pub fn catalog() -> &'static [OptionSpec] {
    static CAT: OnceLock<Vec<OptionSpec>> = OnceLock::new();
    CAT.get_or_init(|| {
        serde_json::from_str(CATALOG_JSON).expect("embedded catalog.json must be valid JSON")
    })
}

pub fn catalog_by_id() -> &'static HashMap<String, &'static OptionSpec> {
    static MAP: OnceLock<HashMap<String, &'static OptionSpec>> = OnceLock::new();
    MAP.get_or_init(|| {
        catalog()
            .iter()
            .map(|spec| (spec.id.clone(), spec))
            .collect()
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn loads_embedded_catalog() {
        assert!(catalog().len() > 20);
        assert!(catalog_by_id().contains_key("general.gaps_in"));
    }
}
