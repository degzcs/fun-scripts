use crate::error::DollarTodayError;
use crate::rate_scraper::RateScraper;

pub struct StaticRate {
    rate: f64,
}

impl StaticRate {
    pub fn new(rate: f64) -> Self {
        Self { rate }
    }
}

impl RateScraper for StaticRate {
    fn label(&self) -> String {
        "Static".to_string()
    }

    fn fetch(&self) -> Result<f64, DollarTodayError> {
        Ok(self.rate)
    }
}
