use crate::rate_provider::RateResult;
use crate::rate_repository::{DbStats, GrowthGroup};
use crate::tui::time_range::TimeRange;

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
    SelectRange(TimeRange),
    DbStats(DbStats),
    Quit,
}
