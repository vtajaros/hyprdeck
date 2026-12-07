//! Embedded data-driven dispatcher catalog and categories JSON.

use serde_json::Value;

const DISPATCHERS_JSON: &str = include_str!("../data/dispatchers.json");
const CATEGORIES_JSON: &str = include_str!("../data/categories.json");

pub fn dispatchers_json() -> Value {
    serde_json::from_str(DISPATCHERS_JSON).expect("embedded dispatchers.json must be valid JSON")
}

pub fn categories_json() -> Value {
    serde_json::from_str(CATEGORIES_JSON).expect("embedded categories.json must be valid JSON")
}
