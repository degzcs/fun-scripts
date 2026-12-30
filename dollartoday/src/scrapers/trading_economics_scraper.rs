use crate::error::DollarTodayError;
use crate::http_client::HttpClient;
use crate::rate_scraper::{parse_number, RateScraper};
use regex::Regex;
use scraper::{Html, Selector};
use std::sync::Arc;

pub const URL: &str = "https://tradingeconomics.com/colombia/currency";

pub struct TradingEconomicsScraper {
    http: Arc<dyn HttpClient>,
}

impl TradingEconomicsScraper {
    pub fn new(http: Arc<dyn HttpClient>) -> Self {
        Self { http }
    }
}

impl RateScraper for TradingEconomicsScraper {
    fn label(&self) -> String {
        "TradingEconomics".to_string()
    }

    fn fetch(&self) -> Result<f64, DollarTodayError> {
        let body = self.http.get(URL, "text/html,application/xhtml+xml")?;
        let document = Html::parse_document(&body);
        if let Ok(selector) =
            Selector::parse(".table-responsive table tr:nth-child(2) td:nth-child(2)")
        {
            if let Some(element) = document.select(&selector).next() {
                let text: String = element.text().collect();
                if parse_number(Some(&text)).is_ok() {
                    return parse_number(Some(&text));
                }
            }
        }
        let meta_selector = Selector::parse("meta[name=\"description\"]")
            .map_err(|_| DollarTodayError::parse_rate())?;
        let content = document
            .select(&meta_selector)
            .next()
            .and_then(|meta| meta.value().attr("content"));
        let captured = content.and_then(|text| {
            let pattern =
                Regex::new(r"exchange rate (?:rose|fell|remained|stood) to ([\d,.]+)").ok()?;
            pattern
                .captures(text)
                .and_then(|caps| caps.get(1).map(|m| m.as_str().to_string()))
        });
        parse_number(captured.as_deref())
    }
}
