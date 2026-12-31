use crate::rate_provider::RateResult;
use chrono::{DateTime, SecondsFormat, Utc};
use rusqlite::{params, Connection};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

const RETENTION_DAYS: i64 = 100;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum GrowthGroup {
    Day,
    Month,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GrowthPeriod {
    pub label: String,
    pub rows: u64,
    pub bytes: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DbStats {
    pub size_bytes: u64,
    pub rows: u64,
    pub avg_row_bytes: u64,
    pub group: GrowthGroup,
    pub periods: Vec<GrowthPeriod>,
}

pub struct RateRepository {
    path: PathBuf,
    connection: Mutex<Connection>,
}

impl RateRepository {
    pub fn new(path: impl AsRef<Path>) -> Result<Self, String> {
        let path = path.as_ref().to_path_buf();
        if path != Path::new(":memory:") {
            if let Some(parent) = path.parent() {
                if !parent.as_os_str().is_empty() {
                    fs::create_dir_all(parent).map_err(|err| err.to_string())?;
                }
            }
        }
        let connection = Connection::open(&path).map_err(|err| err.to_string())?;
        connection
            .busy_timeout(std::time::Duration::from_millis(5000))
            .map_err(|err| err.to_string())?;
        connection
            .pragma_update(None, "journal_mode", "WAL")
            .map_err(|err| err.to_string())?;
        connection
            .execute_batch(
                "CREATE TABLE IF NOT EXISTS rates (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    source TEXT NOT NULL,
                    rate REAL NOT NULL,
                    fetched_at TEXT NOT NULL,
                    UNIQUE(source, fetched_at)
                );
                CREATE INDEX IF NOT EXISTS idx_rates_source_fetched_at ON rates(source, fetched_at);
                CREATE INDEX IF NOT EXISTS idx_rates_fetched_at ON rates(fetched_at);",
            )
            .map_err(|err| err.to_string())?;
        let repository = Self {
            path,
            connection: Mutex::new(connection),
        };
        repository.prune_expired();
        Ok(repository)
    }

    pub fn save_results(&self, results: &[RateResult]) {
        for result in results {
            if result.ok() {
                if let Some(rate) = result.rate {
                    let _ = self.save_rate(&result.source, rate, result.fetched_at);
                }
            }
        }
        self.prune_expired();
    }

    fn prune_expired(&self) {
        let cutoff = (Utc::now() - chrono::Duration::days(RETENTION_DAYS))
            .to_rfc3339_opts(SecondsFormat::Millis, true);
        if let Ok(connection) = self.connection.lock() {
            let _ = connection.execute(
                "DELETE FROM rates WHERE fetched_at < ?1",
                params![cutoff],
            );
        }
    }

    pub fn save_rate(
        &self,
        source: &str,
        rate: f64,
        fetched_at: DateTime<Utc>,
    ) -> Result<(), String> {
        let connection = self
            .connection
            .lock()
            .map_err(|_| "lock poisoned".to_string())?;
        connection
            .execute(
                "INSERT OR IGNORE INTO rates (source, rate, fetched_at) VALUES (?, ?, ?)",
                params![
                    source,
                    rate,
                    fetched_at.to_rfc3339_opts(SecondsFormat::Millis, true)
                ],
            )
            .map_err(|err| err.to_string())?;
        Ok(())
    }

    pub fn history(
        &self,
        source: &str,
        limit: Option<usize>,
        since: Option<DateTime<Utc>>,
    ) -> Vec<f64> {
        self.history_series(source, limit, since)
            .into_iter()
            .map(|(rate, _)| rate)
            .collect()
    }

    pub fn history_series(
        &self,
        source: &str,
        limit: Option<usize>,
        since: Option<DateTime<Utc>>,
    ) -> Vec<(f64, DateTime<Utc>)> {
        let mut sql = String::from("SELECT rate, fetched_at FROM rates WHERE source = ?");
        let use_since = since.is_some();
        if use_since {
            sql.push_str(" AND fetched_at >= ?");
        }
        sql.push_str(" ORDER BY fetched_at DESC");
        if limit.is_some() {
            sql.push_str(" LIMIT ?");
        }
        let connection = match self.connection.lock() {
            Ok(guard) => guard,
            Err(_) => return Vec::new(),
        };
        let since_text = since.map(|time| time.to_rfc3339_opts(SecondsFormat::Millis, true));
        let limit_value = limit.map(|value| value as i64);
        let mut statement = match connection.prepare(&sql) {
            Ok(statement) => statement,
            Err(_) => return Vec::new(),
        };
        let map_row = |row: &rusqlite::Row<'_>| -> rusqlite::Result<(f64, String)> {
            Ok((row.get(0)?, row.get(1)?))
        };
        let rows: Vec<(f64, String)> = match (since_text.as_deref(), limit_value) {
            (Some(since_text), Some(limit)) => statement
                .query_map(params![source, since_text, limit], map_row)
                .map(|rows| rows.filter_map(Result::ok).collect())
                .unwrap_or_default(),
            (Some(since_text), None) => statement
                .query_map(params![source, since_text], map_row)
                .map(|rows| rows.filter_map(Result::ok).collect())
                .unwrap_or_default(),
            (None, Some(limit)) => statement
                .query_map(params![source, limit], map_row)
                .map(|rows| rows.filter_map(Result::ok).collect())
                .unwrap_or_default(),
            (None, None) => statement
                .query_map(params![source], map_row)
                .map(|rows| rows.filter_map(Result::ok).collect())
                .unwrap_or_default(),
        };
        rows.into_iter()
            .rev()
            .map(|(rate, fetched_at)| {
                let timestamp = DateTime::parse_from_rfc3339(&fetched_at)
                    .map(|value| value.with_timezone(&Utc))
                    .unwrap_or_else(|_| Utc::now());
                (rate, timestamp)
            })
            .collect()
    }

    pub fn latest(&self, source: &str) -> Option<RateResult> {
        let connection = self.connection.lock().ok()?;
        let mut statement = connection
            .prepare(
                "SELECT rate, fetched_at FROM rates WHERE source = ? ORDER BY fetched_at DESC LIMIT 1",
            )
            .ok()?;
        let row: Option<(f64, String)> = statement
            .query_row(params![source], |row| Ok((row.get(0)?, row.get(1)?)))
            .ok();
        let (rate, fetched_at) = row?;
        let timestamp = DateTime::parse_from_rfc3339(&fetched_at)
            .map(|value| value.with_timezone(&Utc))
            .unwrap_or_else(|_| Utc::now());
        Some(RateResult {
            source: source.to_string(),
            rate: Some(rate),
            fetched_at: timestamp,
            error: None,
        })
    }

    pub fn count(&self, source: Option<&str>) -> u64 {
        let connection = match self.connection.lock() {
            Ok(guard) => guard,
            Err(_) => return 0,
        };
        match source {
            Some(source) => connection
                .query_row(
                    "SELECT COUNT(*) FROM rates WHERE source = ?",
                    params![source],
                    |row| row.get::<_, i64>(0),
                )
                .unwrap_or(0) as u64,
            None => connection
                .query_row("SELECT COUNT(*) FROM rates", [], |row| row.get::<_, i64>(0))
                .unwrap_or(0) as u64,
        }
    }

    pub fn size_bytes(&self) -> u64 {
        if self.path == Path::new(":memory:") {
            return 0;
        }
        let base = self.path.to_string_lossy();
        [
            base.to_string(),
            format!("{base}-wal"),
            format!("{base}-shm"),
        ]
        .iter()
        .filter_map(|path| fs::metadata(path).ok().map(|meta| meta.len()))
        .sum()
    }

    pub fn stats(&self, group: GrowthGroup, periods: usize) -> DbStats {
        let size = self.size_bytes();
        let total = self.count(None);
        let avg_row_bytes = if total == 0 {
            0
        } else {
            (size as f64 / total as f64).round() as u64
        };
        let key_length = if group == GrowthGroup::Month { 7 } else { 10 };
        let connection = match self.connection.lock() {
            Ok(guard) => guard,
            Err(_) => {
                return DbStats {
                    size_bytes: size,
                    rows: total,
                    avg_row_bytes,
                    group,
                    periods: Vec::new(),
                }
            }
        };
        let mut statement = match connection.prepare(
            "SELECT substr(fetched_at, 1, ?) AS period, COUNT(*) AS total FROM rates GROUP BY period ORDER BY period DESC LIMIT ?",
        ) {
            Ok(statement) => statement,
            Err(_) => {
                return DbStats {
                    size_bytes: size,
                    rows: total,
                    avg_row_bytes,
                    group,
                    periods: Vec::new(),
                }
            }
        };
        let mut rows: Vec<(String, u64)> = statement
            .query_map(params![key_length, periods as i64], |row| {
                Ok((row.get::<_, String>(0)?, row.get::<_, i64>(1)? as u64))
            })
            .map(|rows| rows.filter_map(Result::ok).collect())
            .unwrap_or_default();
        rows.reverse();
        let period_data = rows
            .into_iter()
            .map(|(label, period_rows)| GrowthPeriod {
                label,
                rows: period_rows,
                bytes: period_rows * avg_row_bytes,
            })
            .collect();
        DbStats {
            size_bytes: size,
            rows: total,
            avg_row_bytes,
            group,
            periods: period_data,
        }
    }
}
