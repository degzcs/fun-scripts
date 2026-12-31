use crate::async_control::{default_run_dir, home_dir, AsyncControl};
use crate::async_worker;
use crate::error::DollarTodayError;
use crate::formatter::{format_cop, signed_number};
use crate::i18n::{t, Language};
use crate::ops::health::Health;
use crate::rate_provider::{FetchProvider, PersistingProvider, RateProvider};
use crate::rate_repository::{GrowthGroup, RateRepository};
use crate::source_registry::{RateSource, SourceRegistry};
use crate::tui::app::App;
use crate::tui::state::State;
use crate::tui::update::HISTORY_LIMIT;
use chrono::{Duration, Utc};
use std::sync::Arc;

pub struct Cli {
    registry: Arc<dyn RateSource>,
}

impl Default for Cli {
    fn default() -> Self {
        Self {
            registry: Arc::new(SourceRegistry::default_http()),
        }
    }
}

impl Cli {
    pub fn with_registry(registry: Arc<dyn RateSource>) -> Self {
        Self { registry }
    }

    pub fn run(&self, args: Vec<String>) -> Result<(), DollarTodayError> {
        let options = Options::parse(&args)?;
        if options.help {
            print_help();
            return Ok(());
        }
        if options.version {
            println!("dollartoday 0.1.0");
            return Ok(());
        }
        let language = if options.spanish {
            Language::Es
        } else {
            Language::En
        };
        if options.interval <= 0.0 {
            return Err(validation_error(language, "err_interval_positive"));
        }
        if options.hours.is_some() && options.days.is_some() {
            return Err(validation_error(language, "err_hours_or_days"));
        }
        if let Some(hours) = options.hours {
            if hours <= 0 {
                return Err(validation_error(language, "err_hours_positive"));
            }
        }
        if let Some(days) = options.days {
            if days <= 0 {
                return Err(validation_error(language, "err_days_positive"));
            }
        }
        if options.rate.is_some() && options.compare.is_none() {
            return Err(validation_error(language, "err_rate_requires_compare"));
        }
        if options.compare.as_deref() == Some("trm") && options.rate.is_none() {
            return Err(validation_error(language, "err_compare_trm_requires_rate"));
        }
        if options.async_start && options.async_stop {
            return Err(validation_error(language, "err_async_start_stop"));
        }
        if options.async_start && options.no_store {
            return Err(validation_error(language, "err_async_requires_storage"));
        }
        if options.info && (options.async_start || options.async_stop) {
            return Err(validation_error(language, "err_info_async_conflict"));
        }
        if let Some(compare) = &options.compare {
            if !self.registry.has_key(compare) {
                return Err(DollarTodayError::UnknownSource(format!(
                    "Unknown source: {compare}"
                )));
            }
        }
        if let Some(source) = &options.source {
            if !self.registry.has_key(source) {
                return Err(DollarTodayError::UnknownSource(format!(
                    "Unknown source: {source}"
                )));
            }
        }

        if options.async_worker {
            let db = options.db.clone().unwrap_or_else(default_db_path);
            return async_worker::run(options.interval, &db).map_err(DollarTodayError::Message);
        }
        if options.async_start {
            let db = options.db.clone().unwrap_or_else(default_db_path);
            let control = AsyncControl::new(default_run_dir());
            let pid = control
                .start(options.interval, &db)
                .map_err(|err| DollarTodayError::Message(strip_icon(err)))?;
            println!("✅ Async collector started (PID {pid})");
            return Ok(());
        }
        if options.async_stop {
            let control = AsyncControl::new(default_run_dir());
            return match control
                .stop()
                .map_err(|err| DollarTodayError::Message(strip_icon(err)))?
            {
                Some(pid) => {
                    println!("✅ Async collector stopped (PID {pid})");
                    Ok(())
                }
                None => {
                    println!("ℹ️  Async collector is not running");
                    Ok(())
                }
            };
        }
        if options.info {
            Health::new(default_run_dir()).print();
            return Ok(());
        }

        if options.single_shot() {
            return self.single_shot(&options, language);
        }
        self.run_tui(&options, language)
    }

    fn single_shot(&self, options: &Options, language: Language) -> Result<(), DollarTodayError> {
        if let Some(compare) = &options.compare {
            return self.run_compare(options, compare, language);
        }
        let source = options.source.clone().unwrap_or_else(|| "te".to_string());
        let rate = self.registry.fetch_rate(&source)?;
        let label = self.registry.label_for(&source)?;
        if let Some(usd) = options.usd {
            println!(
                "💵 {} USD ≈ {} COP ({label})",
                trim_float(usd),
                format_cop(usd * rate, 2)
            );
        } else if let Some(cop) = options.cop {
            println!(
                "💵 {} COP ≈ {} USD ({label})",
                format_cop(cop, 2),
                format_usd(cop / rate)
            );
        } else {
            println!("💵 1 USD ≈ {} COP ({label})", format_cop(rate, 2));
        }
        if options.store_enabled() {
            let path = options.db.clone().unwrap_or_else(default_db_path);
            let repository = RateRepository::new(&path)
                .map_err(|err| DollarTodayError::Message(format!("❌ {err}")))?;
            repository
                .save_rate(&source, rate, Utc::now())
                .map_err(|err| {
                    DollarTodayError::Message(format!("❌ Could not save rate: {err}"))
                })?;
        }
        let _ = language;
        Ok(())
    }

    fn run_compare(
        &self,
        options: &Options,
        compare: &str,
        language: Language,
    ) -> Result<(), DollarTodayError> {
        let (ref_label, ref_rate) = match options.rate {
            Some(rate) => (t(language, "compare_manual", &[]), rate),
            None => (
                t(language, "compare_official", &[]),
                self.registry.fetch_rate("trm")?,
            ),
        };
        let comparison_rate = self.registry.fetch_rate(compare)?;
        let comparison_label = self.registry.label_for(compare)?;
        let difference = comparison_rate - ref_rate;
        let percent = if ref_rate == 0.0 {
            0.0
        } else {
            (difference / ref_rate) * 100.0
        };
        println!("{ref_label}: {} COP", format_cop(ref_rate, 2));
        println!("{comparison_label}: {} COP", format_cop(comparison_rate, 2));
        println!(
            "{}",
            t(
                language,
                "compare_diff_line",
                &[
                    ("amount", &signed_number(difference, 2)),
                    ("pct", &signed_number(percent, 2)),
                ]
            )
        );
        println!(
            "{}",
            t(
                language,
                "compare_usd_line",
                &[
                    ("amount", "100"),
                    ("label", &comparison_label),
                    ("cop", &format_cop(100.0 * comparison_rate, 2)),
                ]
            )
        );
        println!(
            "{}",
            t(
                language,
                "compare_cop_line",
                &[
                    ("amount", "1000000"),
                    ("label", &comparison_label),
                    ("usd", &format_usd(1_000_000.0 / comparison_rate)),
                ]
            )
        );
        if let Some(usd) = options.usd {
            println!(
                "{}",
                t(
                    language,
                    "compare_usd_diff",
                    &[("amount", &signed_number(difference * usd, 2))]
                )
            );
        }
        if let Some(cop) = options.cop {
            println!(
                "{}",
                t(
                    language,
                    "compare_cop_diff",
                    &[(
                        "amount",
                        &format_usd(cop * (1.0 / comparison_rate - 1.0 / ref_rate))
                    )]
                )
            );
        }
        Ok(())
    }

    fn run_tui(&self, options: &Options, language: Language) -> Result<(), DollarTodayError> {
        let repository = if options.store_enabled() {
            let path = options.db.clone().unwrap_or_else(default_db_path);
            Some(Arc::new(RateRepository::new(&path).map_err(|err| {
                DollarTodayError::Message(format!("❌ {err}"))
            })?))
        } else {
            None
        };
        let base_provider = RateProvider::new(self.registry.clone());
        let provider: Arc<dyn FetchProvider> = if let Some(repository) = &repository {
            Arc::new(PersistingProvider::new(
                Box::new(base_provider),
                repository.clone(),
            ))
        } else {
            Arc::new(base_provider)
        };
        let sources = self.registry.keys();
        let selected = sources.first().cloned().unwrap_or_else(|| "te".to_string());
        let filter = filter_label(options, language);
        let mut state = State::initial(
            options.interval,
            selected,
            sources.clone(),
            filter,
            language,
        );
        if let Some(repository) = &repository {
            let since = if let Some(hours) = options.hours {
                Some(Utc::now() - Duration::hours(hours))
            } else {
                options.days.map(|days| Utc::now() - Duration::days(days))
            };
            for source in &sources {
                if let Some(latest) = repository.latest(source) {
                    state.snapshots.insert(source.clone(), latest);
                }
                let series = repository.history_series(source, Some(HISTORY_LIMIT), since);
                let rates = series.iter().map(|(rate, _)| *rate).collect();
                let times = series.iter().map(|(_, time)| *time).collect();
                state.history.insert(source.clone(), rates);
                state.history_times.insert(source.clone(), times);
            }
            state.growth_group = GrowthGroup::Day;
        }
        App::new(
            provider,
            repository,
            state,
            crate::tui::alert_store::AlertStore::new(
                crate::tui::alert_store::AlertStore::default_path(),
            ),
        )
        .run()
        .map_err(DollarTodayError::Message)
    }
}

#[derive(Debug, Default)]
pub struct Options {
    pub once: bool,
    pub source: Option<String>,
    pub compare: Option<String>,
    pub rate: Option<f64>,
    pub cop: Option<f64>,
    pub usd: Option<f64>,
    pub hours: Option<i64>,
    pub days: Option<i64>,
    pub interval: f64,
    pub spanish: bool,
    pub no_store: bool,
    pub store: bool,
    pub db: Option<String>,
    pub async_start: bool,
    pub async_stop: bool,
    pub async_worker: bool,
    pub info: bool,
    pub help: bool,
    pub version: bool,
}

impl Options {
    pub fn parse<S: AsRef<str>>(args: &[S]) -> Result<Self, DollarTodayError> {
        let mut options = Options {
            interval: 300.0,
            ..Default::default()
        };
        let mut index = 0;
        while index < args.len() {
            let raw = args[index].as_ref();
            let (name, inline) = match raw.split_once('=') {
                Some((name, value)) if name.starts_with("--") => (name, Some(value.to_string())),
                _ => (raw, None),
            };
            let value = |index: &mut usize| -> Result<String, DollarTodayError> {
                if let Some(value) = inline.clone() {
                    return Ok(value);
                }
                *index += 1;
                args.get(*index)
                    .map(|value| value.as_ref().to_string())
                    .ok_or_else(|| {
                        DollarTodayError::Message(format!("❌ missing value for {name}"))
                    })
            };
            match name {
                "--once" => options.once = true,
                "--source" => options.source = Some(value(&mut index)?),
                "--compare" => options.compare = Some(value(&mut index)?),
                "--rate" => options.rate = Some(parse_float(&value(&mut index)?)?),
                "--cop" => options.cop = Some(parse_float(&value(&mut index)?)?),
                "--usd" => options.usd = Some(parse_float(&value(&mut index)?)?),
                "--hours" => options.hours = Some(parse_int(&value(&mut index)?)?),
                "--days" => options.days = Some(parse_int(&value(&mut index)?)?),
                "--interval" => options.interval = parse_float(&value(&mut index)?)?,
                "--spanish" => options.spanish = true,
                "--no-store" => options.no_store = true,
                "--store" => options.store = true,
                "--db" => options.db = Some(value(&mut index)?),
                "--async-start" => options.async_start = true,
                "--async-stop" => options.async_stop = true,
                "--async-worker" => options.async_worker = true,
                "--info" => options.info = true,
                "--help" | "-h" => options.help = true,
                "--version" | "-v" => options.version = true,
                other => {
                    return Err(DollarTodayError::Message(format!(
                        "❌ unknown option: {other}"
                    )))
                }
            }
            index += 1;
        }
        Ok(options)
    }

    pub fn single_shot(&self) -> bool {
        self.once
            || self.source.is_some()
            || self.compare.is_some()
            || self.cop.is_some()
            || self.usd.is_some()
            || self.rate.is_some()
    }

    pub fn store_enabled(&self) -> bool {
        !self.no_store
    }
}

fn validation_error(language: Language, key: &str) -> DollarTodayError {
    let text = t(language, key, &[]);
    DollarTodayError::Message(text.trim_start_matches("❌ ").to_string())
}

fn strip_icon(error: DollarTodayError) -> String {
    error.to_string().trim_start_matches("❌ ").to_string()
}

fn parse_float(value: &str) -> Result<f64, DollarTodayError> {
    value
        .replace(',', "")
        .parse()
        .map_err(|_| DollarTodayError::Message(format!("❌ invalid number: {value}")))
}

fn parse_int(value: &str) -> Result<i64, DollarTodayError> {
    value
        .parse()
        .map_err(|_| DollarTodayError::Message(format!("❌ invalid integer: {value}")))
}

fn trim_float(value: f64) -> String {
    if value == value.trunc() {
        format!("{}", value as i64)
    } else {
        format!("{value}")
            .trim_end_matches('0')
            .trim_end_matches('.')
            .to_string()
    }
}

fn format_usd(value: f64) -> String {
    let rounded = format!("{value:.4}");
    rounded
        .trim_end_matches('0')
        .trim_end_matches('.')
        .to_string()
}

fn filter_label(options: &Options, language: Language) -> Option<String> {
    if let Some(hours) = options.hours {
        Some(t(
            language,
            "filter_last_hours",
            &[("n", &hours.to_string())],
        ))
    } else {
        options
            .days
            .map(|days| t(language, "filter_last_days", &[("n", &days.to_string())]))
    }
}

pub fn default_db_path() -> String {
    if let Ok(path) = std::env::var("DOLLARTODAY_DB") {
        return path;
    }
    home_dir()
        .join(".local/share/dollartoday/rates.sqlite3")
        .to_string_lossy()
        .to_string()
}

fn print_help() {
    println!(
        "Usage: dollartoday [options]\n\n\
No arguments launch the live terminal dashboard.\n\n\
Options:\n\
  --once                  Fetch a single quote and exit\n\
  --source KEY            Source to query (te, trm, google)\n\
  --compare KEY           Compare reference against KEY (e.g. trm, te, google)\n\
  --rate VALUE            Manual reference rate for --compare\n\
  --usd VALUE             Convert USD to COP\n\
  --cop VALUE             Convert COP to USD\n\
  --hours N               TUI: show only the last N hours\n\
  --days N                TUI: show only the last N days\n\
  --interval SECONDS      Poll interval (default 300)\n\
  --spanish               Use Spanish labels\n\
  --db PATH               SQLite database path\n\
  --no-store              Disable SQLite persistence\n\
  --async-start           Start background collector\n\
  --async-stop            Stop background collector\n\
  --info                  Show collector process information\n\
  --help                  Show this help\n\
  --version               Show version"
    );
}
