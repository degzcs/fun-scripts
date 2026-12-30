use crate::error::DollarTodayError;
use crate::http_client::HttpClient;
use crate::rate_scraper::{parse_number, RateScraper};
use serde_json::Value;
use std::sync::Arc;

pub const URL: &str =
    "https://www.datos.gov.co/resource/32sa-8pi3.json?$limit=1&$order=vigenciadesde DESC";

pub struct TrmScraper {
    http: Arc<dyn HttpClient>,
}

impl TrmScraper {
    pub fn new(http: Arc<dyn HttpClient>) -> Self {
        Self { http }
    }
}

impl RateScraper for TrmScraper {
    fn label(&self) -> String {
        "TRM".to_string()
    }

    fn fetch(&self) -> Result<f64, DollarTodayError> {
        let body = self.http.get(URL, "application/json")?;
        let data: Value =
            serde_json::from_str(&body).map_err(|_| DollarTodayError::parse_rate())?;
        let first = data.as_array().and_then(|items| items.first());
        let value = first.and_then(|item| item.get("valor"));
        match value {
            Some(Value::String(text)) => parse_number(Some(text)),
            Some(Value::Number(number)) => parse_number(Some(&number.to_string())),
            _ => Err(DollarTodayError::parse_rate()),
        }
    }
}
