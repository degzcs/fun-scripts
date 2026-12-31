use crate::error::DollarTodayError;
use crate::http_client::HttpClient;
use crate::rate_scraper::{parse_number, RateScraper};
use scraper::{Html, Selector};
use std::sync::Arc;

pub const URL: &str = "https://www.google.com/finance/quote/USD-COP?hl=en&gl=us";
pub const USER_AGENT: &str =
    "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)";

pub struct GoogleFinanceScraper {
    http: Arc<dyn HttpClient>,
}

impl GoogleFinanceScraper {
    pub fn new(http: Arc<dyn HttpClient>) -> Self {
        Self { http }
    }
}

impl RateScraper for GoogleFinanceScraper {
    fn label(&self) -> String {
        "Google".to_string()
    }

    fn fetch(&self) -> Result<f64, DollarTodayError> {
        let body = self
            .http
            .get_with_user_agent(URL, "text/html,application/xhtml+xml", USER_AGENT)?;
        let document = Html::parse_document(&body);
        if let Ok(selector) = Selector::parse("div.N6SYTe span") {
            if let Some(element) = document.select(&selector).next() {
                let text: String = element.text().collect();
                if let Ok(rate) = parse_number(Some(&text)) {
                    return Ok(rate);
                }
            }
        }
        if let Ok(selector) = Selector::parse("[data-last-price]") {
            if let Some(element) = document.select(&selector).next() {
                if let Some(price) = element.value().attr("data-last-price") {
                    return parse_number(Some(price));
                }
            }
        }
        Err(DollarTodayError::parse_rate())
    }
}
