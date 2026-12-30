use crate::source_registry::RateSource;
use chrono::{DateTime, Utc};
use std::sync::Arc;

#[derive(Debug, Clone, PartialEq)]
pub struct RateResult {
    pub source: String,
    pub rate: Option<f64>,
    pub fetched_at: DateTime<Utc>,
    pub error: Option<String>,
}

impl RateResult {
    pub fn ok(&self) -> bool {
        self.error.is_none()
    }
}

pub trait FetchProvider: Send + Sync {
    fn fetch(&self, sources: &[String]) -> Vec<RateResult>;
}

pub struct RateProvider {
    registry: Arc<dyn RateSource>,
}

impl RateProvider {
    pub fn new(registry: Arc<dyn RateSource>) -> Self {
        Self { registry }
    }
}

impl FetchProvider for RateProvider {
    fn fetch(&self, sources: &[String]) -> Vec<RateResult> {
        sources
            .iter()
            .map(|source| match self.registry.fetch_rate(source) {
                Ok(rate) => RateResult {
                    source: source.clone(),
                    rate: Some(rate),
                    fetched_at: Utc::now(),
                    error: None,
                },
                Err(err) => RateResult {
                    source: source.clone(),
                    rate: None,
                    fetched_at: Utc::now(),
                    error: Some(err.to_string()),
                },
            })
            .collect()
    }
}

type OnSave = Arc<dyn Fn(&[RateResult]) + Send + Sync>;

pub struct PersistingProvider {
    provider: Box<dyn FetchProvider>,
    repository: Arc<crate::rate_repository::RateRepository>,
    on_save: Option<OnSave>,
}

impl PersistingProvider {
    pub fn new(
        provider: Box<dyn FetchProvider>,
        repository: Arc<crate::rate_repository::RateRepository>,
    ) -> Self {
        Self {
            provider,
            repository,
            on_save: None,
        }
    }

    #[cfg(test)]
    pub fn with_recorder(
        provider: Box<dyn FetchProvider>,
        repository: crate::rate_repository::RateRepository,
        on_save: OnSave,
    ) -> Self {
        Self {
            provider,
            repository: Arc::new(repository),
            on_save: Some(on_save),
        }
    }
}

impl FetchProvider for PersistingProvider {
    fn fetch(&self, sources: &[String]) -> Vec<RateResult> {
        let results = self.provider.fetch(sources);
        self.repository.save_results(&results);
        if let Some(callback) = &self.on_save {
            callback(&results);
        }
        results
    }
}
