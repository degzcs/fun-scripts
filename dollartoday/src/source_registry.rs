use crate::error::DollarTodayError;
use crate::http_client::{HttpClient, NetHttpClient};
use crate::rate_scraper::RateScraper;
use crate::scrapers::google_finance_scraper::GoogleFinanceScraper;
use crate::scrapers::trading_economics_scraper::TradingEconomicsScraper;
use crate::scrapers::trm_scraper::TrmScraper;
use std::collections::HashMap;
use std::sync::Arc;

pub trait RateSource: Send + Sync {
    fn keys(&self) -> Vec<String>;
    fn has_key(&self, key: &str) -> bool;
    fn compare_keys(&self) -> Vec<String>;
    fn label_for(&self, key: &str) -> Result<String, DollarTodayError>;
    fn fetch_rate(&self, key: &str) -> Result<f64, DollarTodayError>;
}

pub struct SourceRegistry {
    order: Vec<String>,
    scrapers: HashMap<String, Box<dyn RateScraper>>,
}

impl SourceRegistry {
    pub fn empty() -> Self {
        Self {
            order: Vec::new(),
            scrapers: HashMap::new(),
        }
    }

    pub fn default_http() -> Self {
        let http: Arc<dyn HttpClient> = Arc::new(NetHttpClient::new());
        Self::with_http(http)
    }

    pub fn with_http(http: Arc<dyn HttpClient>) -> Self {
        let mut registry = Self::empty();
        registry.register("te", Box::new(TradingEconomicsScraper::new(http.clone())));
        registry.register("trm", Box::new(TrmScraper::new(http.clone())));
        registry.register("google", Box::new(GoogleFinanceScraper::new(http)));
        registry
    }

    pub fn register(&mut self, key: &str, scraper: Box<dyn RateScraper>) -> &mut Self {
        if !self.scrapers.contains_key(key) {
            self.order.push(key.to_string());
        }
        self.scrapers.insert(key.to_string(), scraper);
        self
    }

    pub fn has_key(&self, key: &str) -> bool {
        self.scrapers.contains_key(key)
    }
}

impl RateSource for SourceRegistry {
    fn keys(&self) -> Vec<String> {
        self.order.clone()
    }

    fn has_key(&self, key: &str) -> bool {
        self.scrapers.contains_key(key)
    }

    fn compare_keys(&self) -> Vec<String> {
        self.keys()
    }

    fn label_for(&self, key: &str) -> Result<String, DollarTodayError> {
        self.scrapers
            .get(key)
            .map(|scraper| scraper.label())
            .ok_or_else(|| DollarTodayError::UnknownSource(format!("Unknown source: {key}")))
    }

    fn fetch_rate(&self, key: &str) -> Result<f64, DollarTodayError> {
        self.scrapers
            .get(key)
            .ok_or_else(|| DollarTodayError::UnknownSource(format!("Unknown source: {key}")))?
            .fetch()
    }
}
