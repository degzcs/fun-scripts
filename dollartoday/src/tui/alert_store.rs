use crate::async_control::default_run_dir;
use serde_json::Value;
use std::fs;
use std::path::PathBuf;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct AlertConfig {
    pub threshold: Option<f64>,
    pub armed: bool,
}

impl Default for AlertConfig {
    fn default() -> Self {
        Self {
            threshold: None,
            armed: true,
        }
    }
}

#[derive(Debug, Clone)]
pub struct AlertStore {
    path: PathBuf,
}

impl AlertStore {
    pub fn new(path: impl Into<PathBuf>) -> Self {
        Self { path: path.into() }
    }

    pub fn default_path() -> PathBuf {
        default_run_dir().join("alert.json")
    }

    pub fn load(&self) -> AlertConfig {
        let Ok(content) = fs::read_to_string(&self.path) else {
            return AlertConfig::default();
        };
        let Ok(value) = serde_json::from_str::<Value>(&content) else {
            return AlertConfig::default();
        };
        let threshold = value
            .get("threshold")
            .and_then(Value::as_f64)
            .filter(|value| value.is_finite() && *value > 0.0);
        let armed = value.get("armed").and_then(Value::as_bool).unwrap_or(true);
        AlertConfig {
            threshold,
            armed: if threshold.is_some() { armed } else { true },
        }
    }

    pub fn save(&self, config: &AlertConfig) -> Result<(), String> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent).map_err(|error| error.to_string())?;
        }
        let payload = serde_json::json!({
            "threshold": config.threshold,
            "armed": config.armed,
        });
        fs::write(&self.path, payload.to_string()).map_err(|error| error.to_string())
    }
}
