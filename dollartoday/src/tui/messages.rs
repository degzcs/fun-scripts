use crate::rate_provider::RateResult;
use crate::rate_repository::{DbStats, GrowthGroup};

#[derive(Debug, Clone)]
pub enum Message {
    FetchStarted,
    Fetched(Vec<RateResult>),
    Failed(String),
    Key(char),
    SelectSource(String),
    SelectGrowthGroup(GrowthGroup),
    MoveSelection(i32),
    Zoom(i32),
    DbStats(DbStats),
    Quit,
}
