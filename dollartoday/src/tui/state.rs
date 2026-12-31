use crate::i18n::Language;
use crate::rate_provider::RateResult;
use crate::rate_repository::{DbStats, GrowthGroup};
use crate::tui::time_range::TimeRange;
use chrono::{DateTime, Utc};
use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq)]
pub struct AlertNotice {
    pub source: String,
    pub rate: f64,
    pub threshold: f64,
}

#[derive(Debug, Clone)]
pub struct State {
    pub interval: f64,
    pub selected: String,
    pub sources: Vec<String>,
    pub snapshots: HashMap<String, RateResult>,
    pub history: HashMap<String, Vec<f64>>,
    pub history_times: HashMap<String, Vec<DateTime<Utc>>>,
    pub fetching: bool,
    pub quit: bool,
    pub status: String,
    pub filter: Option<String>,
    pub db_stats: Option<DbStats>,
    pub growth_group: GrowthGroup,
    pub language: Language,
    pub selected_index: Option<usize>,
    pub zoom_level: usize,
    pub range: TimeRange,
    pub alert_threshold: Option<f64>,
    pub alert_armed: bool,
    pub alert_input: Option<String>,
    pub alert_invalid: bool,
    pub alert_notice: Option<AlertNotice>,
}

impl State {
    pub fn initial(
        interval: f64,
        selected: String,
        sources: Vec<String>,
        filter: Option<String>,
        language: Language,
    ) -> Self {
        let history = sources
            .iter()
            .map(|source| (source.clone(), Vec::new()))
            .collect();
        let history_times = sources
            .iter()
            .map(|source| (source.clone(), Vec::new()))
            .collect();
        Self {
            interval,
            selected,
            sources,
            snapshots: HashMap::new(),
            history,
            history_times,
            fetching: false,
            quit: false,
            status: "starting".to_string(),
            filter,
            db_stats: None,
            growth_group: GrowthGroup::Day,
            language,
            selected_index: None,
            zoom_level: 0,
            range: TimeRange::Day,
            alert_threshold: None,
            alert_armed: true,
            alert_input: None,
            alert_invalid: false,
            alert_notice: None,
        }
    }
}
