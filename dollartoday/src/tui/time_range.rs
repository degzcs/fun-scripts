use chrono::{DateTime, Duration, Local, TimeZone, Utc};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum TimeRange {
    #[default]
    Day,
    FiveDays,
    TenDays,
    ThirtyDays,
    SixtyDays,
    All,
}

pub const VALUES: [TimeRange; 6] = [
    TimeRange::Day,
    TimeRange::FiveDays,
    TimeRange::TenDays,
    TimeRange::ThirtyDays,
    TimeRange::SixtyDays,
    TimeRange::All,
];

impl TimeRange {
    pub fn label(self) -> &'static str {
        match self {
            TimeRange::Day => "1D",
            TimeRange::FiveDays => "5D",
            TimeRange::TenDays => "10D",
            TimeRange::ThirtyDays => "30D",
            TimeRange::SixtyDays => "60D",
            TimeRange::All => "MAX",
        }
    }

    pub fn next(self) -> Self {
        let index = VALUES.iter().position(|value| *value == self).unwrap_or(0);
        VALUES[(index + 1) % VALUES.len()]
    }
}

pub fn start_index(range: TimeRange, times: &[DateTime<Utc>]) -> usize {
    if range == TimeRange::All || times.is_empty() {
        return 0;
    }
    let Some(latest) = times.iter().max() else {
        return 0;
    };
    let Some(cutoff) = cutoff(range, latest) else {
        return 0;
    };
    times
        .iter()
        .position(|time| time >= &cutoff)
        .unwrap_or(times.len())
}

fn cutoff(range: TimeRange, latest: &DateTime<Utc>) -> Option<DateTime<Utc>> {
    let days = match range {
        TimeRange::Day => 0,
        TimeRange::FiveDays => 4,
        TimeRange::TenDays => 9,
        TimeRange::ThirtyDays => 29,
        TimeRange::SixtyDays => 59,
        TimeRange::All => return None,
    };
    let local_latest = latest.with_timezone(&Local);
    let target_date = local_latest.date_naive() - Duration::days(days);
    let naive = target_date.and_hms_opt(0, 0, 0)?;
    let local = Local
        .from_local_datetime(&naive)
        .earliest()
        .or_else(|| Local.from_local_datetime(&naive).latest())?;
    Some(local.with_timezone(&Utc))
}
