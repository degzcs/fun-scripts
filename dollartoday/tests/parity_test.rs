use chrono::{Duration, TimeZone, Utc};
use dollartoday::async_control::AsyncControl;
use dollartoday::cli::{Cli, Options};
use dollartoday::error::DollarTodayError;
use dollartoday::formatter::{format_bytes, format_cop, signed_number};
use dollartoday::http_client::HttpClient;
use dollartoday::i18n::{t, Language};
use dollartoday::ops::health::parse_ps;
use dollartoday::rate_provider::{FetchProvider, PersistingProvider, RateProvider, RateResult};
use dollartoday::rate_repository::{GrowthGroup, RateRepository};
use dollartoday::rate_scraper::RateScraper;
use dollartoday::scrapers::google_finance_scraper::GoogleFinanceScraper;
use dollartoday::scrapers::trading_economics_scraper::TradingEconomicsScraper;
use dollartoday::scrapers::trm_scraper::TrmScraper;
use dollartoday::source_registry::{RateSource, SourceRegistry};
use dollartoday::tui::alert_store::{AlertConfig, AlertStore};
use dollartoday::tui::chart::{braille, sparkline};
use dollartoday::tui::messages::Message;
use dollartoday::tui::state::{AlertNotice, State};
use dollartoday::tui::time_range::TimeRange;
use dollartoday::tui::update::update;
use dollartoday::tui::view::render;
use std::sync::Arc;
use tempfile::tempdir;

struct FakeHttp {
    body: String,
}

impl HttpClient for FakeHttp {
    fn get(&self, _url: &str, _accept: &str) -> Result<String, DollarTodayError> {
        Ok(self.body.clone())
    }
}

struct FakeSource;

impl RateSource for FakeSource {
    fn keys(&self) -> Vec<String> {
        vec!["te".to_string(), "trm".to_string()]
    }
    fn has_key(&self, key: &str) -> bool {
        key == "te" || key == "trm"
    }
    fn compare_keys(&self) -> Vec<String> {
        self.keys()
    }
    fn label_for(&self, key: &str) -> Result<String, DollarTodayError> {
        match key {
            "te" => Ok("TradingEconomics".to_string()),
            "trm" => Ok("TRM".to_string()),
            other => Err(DollarTodayError::UnknownSource(other.to_string())),
        }
    }
    fn fetch_rate(&self, key: &str) -> Result<f64, DollarTodayError> {
        match key {
            "te" => Ok(4000.5),
            "trm" => Ok(3900.0),
            other => Err(DollarTodayError::UnknownSource(other.to_string())),
        }
    }
}

struct FakeProvider;

impl FetchProvider for FakeProvider {
    fn fetch(&self, sources: &[String]) -> Vec<RateResult> {
        sources
            .iter()
            .map(|source| RateResult {
                source: source.clone(),
                rate: Some(4000.0),
                fetched_at: Utc::now(),
                error: None,
            })
            .collect()
    }
}

fn sample_state() -> State {
    let state = State::initial(
        60.0,
        "te".to_string(),
        vec!["te".to_string(), "trm".to_string()],
        Some("last 2 h".to_string()),
        Language::En,
    );
    let now = Utc::now();
    let results = vec![
        RateResult {
            source: "te".to_string(),
            rate: Some(4000.0),
            fetched_at: now - Duration::minutes(2),
            error: None,
        },
        RateResult {
            source: "trm".to_string(),
            rate: Some(3890.0),
            fetched_at: now - Duration::minutes(1),
            error: None,
        },
        RateResult {
            source: "trm".to_string(),
            rate: Some(3900.0),
            fetched_at: now,
            error: None,
        },
        RateResult {
            source: "te".to_string(),
            rate: Some(4010.0),
            fetched_at: now,
            error: None,
        },
    ];
    update(state.clone(), Message::Fetched(results))
}

#[test]
fn formatter_matches_colombian_conventions() {
    assert_eq!(format_cop(4012.5, 2), "4.012,5");
    assert_eq!(format_cop(4012.0, 2), "4.012");
    assert_eq!(format_cop(-4012.346, 2), "-4.012,35");
    assert_eq!(signed_number(10.0, 2), "+10,00");
    assert_eq!(format_bytes(0), "0 B");
    assert_eq!(format_bytes(1536), "1,5 KB");
}

#[test]
fn chart_renders_braille_and_sparkline() {
    let rows = braille(&[1.0, 2.0, 1.5, 3.0], 10, 4);
    assert_eq!(rows.len(), 4);
    assert!(rows.iter().all(|row| row.chars().count() == 10));
    assert_eq!(sparkline(&[1.0, 2.0, 3.0], None).chars().count(), 3);
    assert_eq!(sparkline(&[1.0, 2.0, 3.0, 4.0], Some(2)).chars().count(), 2);
}

#[test]
fn scrapers_parse_html_and_json() {
    let html = r#"<div class="table-responsive"><table><tr><th>A</th><th>B</th></tr><tr><td>x</td><td>4,012.34</td></tr></table></div>"#;
    let scraper = TradingEconomicsScraper::new(Arc::new(FakeHttp {
        body: html.to_string(),
    }));
    assert_eq!(scraper.fetch().unwrap(), 4012.34);

    let real_html = r#"<html><body><div class="table-responsive"><table>
        <thead><tr><th>Crosses</th><th>Price</th></tr></thead>
        <tr data-symbol="USDCOP:CUR"><td>USDCOP</td><td id="p">3,481.4000</td></tr>
        <tr data-symbol="EURCOP:CUR"><td>EURCOP</td><td id="p">3,683.3464</td></tr>
    </table></div></body></html>"#;
    let scraper = TradingEconomicsScraper::new(Arc::new(FakeHttp {
        body: real_html.to_string(),
    }));
    assert_eq!(scraper.fetch().unwrap(), 3481.4);

    let meta = r#"<html><head><meta name="description" content="USDCOP exchange rate rose to 4,030.50 on Thursday"></head></html>"#;
    let scraper = TradingEconomicsScraper::new(Arc::new(FakeHttp {
        body: meta.to_string(),
    }));
    assert_eq!(scraper.fetch().unwrap(), 4030.5);

    let scraper = TrmScraper::new(Arc::new(FakeHttp {
        body: r#"[{"valor":"4012.5"}]"#.to_string(),
    }));
    assert_eq!(scraper.fetch().unwrap(), 4012.5);

    let google_html = r#"<html><body><div class="N6SYTe"><span jsname="Pdsbrc"><span>3,479.2532</span></span></div></body></html>"#;
    let scraper = GoogleFinanceScraper::new(Arc::new(FakeHttp {
        body: google_html.to_string(),
    }));
    assert_eq!(scraper.fetch().unwrap(), 3479.2532);

    let google_fallback = r#"<html><body><div data-last-price="3481.4"></div></body></html>"#;
    let scraper = GoogleFinanceScraper::new(Arc::new(FakeHttp {
        body: google_fallback.to_string(),
    }));
    assert_eq!(scraper.fetch().unwrap(), 3481.4);

    let scraper = GoogleFinanceScraper::new(Arc::new(FakeHttp {
        body: "<html><body>Verifying...</body></html>".to_string(),
    }));
    assert!(scraper.fetch().is_err());
}

#[test]
fn repository_persists_history_latest_and_stats() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("rates.sqlite3");
    let repo = RateRepository::new(&path).unwrap();
    let t1 = Utc.with_ymd_and_hms(2026, 1, 2, 10, 0, 0).unwrap();
    let t2 = t1 + Duration::hours(1);
    let t3 = t2 + Duration::hours(1);
    repo.save_rate("te", 4000.0, t1).unwrap();
    repo.save_rate("te", 4000.0, t1).unwrap();
    repo.save_rate("te", 4001.0, t2).unwrap();
    repo.save_rate("te", 4002.0, t3).unwrap();
    repo.save_rate("trm", 3900.0, t3).unwrap();
    assert_eq!(repo.count(None), 4);
    assert_eq!(repo.count(Some("te")), 3);
    assert_eq!(repo.latest("te").unwrap().rate, Some(4002.0));
    assert_eq!(repo.history("te", None, None), vec![4000.0, 4001.0, 4002.0]);
    assert_eq!(repo.history("te", Some(2), None), vec![4001.0, 4002.0]);
    assert_eq!(repo.history("te", None, Some(t2)), vec![4001.0, 4002.0]);
    let series = repo.history_series("te", None, None);
    assert_eq!(series.len(), 3);
    assert_eq!(series[1].1, t2);
    let stats = repo.stats(GrowthGroup::Day, 7);
    assert_eq!(stats.rows, 4);
    assert_eq!(stats.periods.len(), 1);
    assert_eq!(stats.periods[0].label, "2026-01-02");
    assert_eq!(stats.periods[0].rows, 4);
    assert!(stats.size_bytes > 0);
}

#[test]
fn repository_prunes_rows_older_than_100_days() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("rates.sqlite3");
    let repo = RateRepository::new(&path).unwrap();
    let now = Utc::now();
    repo.save_rate("te", 1.0, now - Duration::days(101))
        .unwrap();
    repo.save_rate("te", 2.0, now - Duration::days(99))
        .unwrap();
    assert_eq!(repo.count(Some("te")), 2);

    repo.save_results(&[RateResult {
        source: "trm".to_string(),
        rate: Some(3.0),
        fetched_at: now,
        error: None,
    }]);
    assert_eq!(repo.count(Some("te")), 1);
    assert_eq!(repo.history("te", None, None), vec![2.0]);
    assert_eq!(repo.count(Some("trm")), 1);

    repo.save_rate("te", 1.0, now - Duration::days(101))
        .unwrap();
    drop(repo);
    let reopened = RateRepository::new(&path).unwrap();
    assert_eq!(reopened.history("te", None, None), vec![2.0]);
}

#[test]
fn registry_provider_and_persisting_provider() {
    let registry = SourceRegistry::with_http(Arc::new(FakeHttp {
        body: "{}".to_string(),
    }));
    assert!(registry.has_key("te"));
    assert_eq!(registry.keys(), vec!["te", "trm", "google"]);
    assert_eq!(registry.label_for("google").unwrap(), "Google");
    assert!(registry.fetch_rate("google").is_err());
    assert!(registry.fetch_rate("te").is_err());

    let dir = tempdir().unwrap();
    let repo = Arc::new(RateRepository::new(dir.path().join("rates.sqlite3")).unwrap());
    let provider = PersistingProvider::new(Box::new(FakeProvider), repo.clone());
    let results = provider.fetch(&["te".to_string(), "trm".to_string()]);
    assert_eq!(results.len(), 2);
    assert_eq!(repo.count(None), 2);
    let rate_provider = RateProvider::new(Arc::new(FakeSource));
    assert_eq!(
        rate_provider.fetch(&["te".to_string()])[0].rate,
        Some(4000.5)
    );
}

#[test]
fn update_handles_keys_sources_growth_and_quit() {
    let state = sample_state();
    assert_eq!(state.history["te"].len(), 2);
    assert_eq!(state.history["te"][1], 4010.0);
    assert_eq!(state.status, "ok");
    assert!(!state.fetching);

    let state = update(state, Message::Key('s'));
    assert_eq!(state.selected, "trm");
    let state = update(state, Message::Key('g'));
    assert_eq!(state.growth_group, GrowthGroup::Month);
    let state = update(state, Message::MoveSelection(-1));
    assert_eq!(state.selected_index, Some(0));
    let state = update(state, Message::MoveSelection(1));
    assert_eq!(state.selected_index, Some(1));
    let state = update(state, Message::Zoom(1));
    assert_eq!(state.zoom_level, 1);
    let state = update(state, Message::Zoom(-1));
    assert_eq!(state.zoom_level, 0);
    let state = update(state, Message::Key('h'));
    assert_eq!(state.selected_index, Some(0));
    let state = update(state, Message::Key('l'));
    assert_eq!(state.selected_index, Some(1));
    let state = update(state, Message::Key('q'));
    assert!(state.quit);
    let state = update(state, Message::Failed("boom".to_string()));
    assert_eq!(state.status, "error: boom");
    assert!(!state.fetching);

    let three = State::initial(
        60.0,
        "te".to_string(),
        vec!["te".to_string(), "trm".to_string(), "google".to_string()],
        None,
        Language::En,
    );
    assert_eq!(
        update(three, Message::Key('3')).selected,
        "google".to_string()
    );
}

#[test]
fn update_cycles_chart_range_and_bounds_selection() {
    let mut state = sample_state();
    assert_eq!(state.range, TimeRange::Day);
    state.selected_index = Some(1);
    state.zoom_level = 2;

    let state = update(state, Message::Key('f'));
    assert_eq!(state.range, TimeRange::FiveDays);
    assert_eq!(state.selected_index, None);
    assert_eq!(state.zoom_level, 2);

    let mut state = state;
    for expected in [
        TimeRange::TenDays,
        TimeRange::ThirtyDays,
        TimeRange::SixtyDays,
        TimeRange::All,
        TimeRange::Day,
    ] {
        state = update(state, Message::Key('f'));
        assert_eq!(state.range, expected);
    }

    state.history.insert("te".to_string(), vec![1.0, 2.0, 3.0]);
    state.history_times.insert(
        "te".to_string(),
        vec![
            Utc.with_ymd_and_hms(2026, 12, 29, 10, 0, 0).unwrap(),
            Utc.with_ymd_and_hms(2026, 12, 30, 10, 0, 0).unwrap(),
            Utc.with_ymd_and_hms(2026, 12, 30, 11, 0, 0).unwrap(),
        ],
    );
    state.selected_index = Some(2);
    let state = update(state, Message::MoveSelection(-1));
    assert_eq!(state.selected_index, Some(1));
    let state = update(state, Message::MoveSelection(-1));
    assert_eq!(state.selected_index, Some(1));
    let state = update(state, Message::MoveSelection(1));
    assert_eq!(state.selected_index, Some(2));
}

#[test]
fn view_range_pills_filter_to_current_day_and_combine_with_zoom() {
    let mut state = sample_state();
    state
        .history
        .insert("te".to_string(), vec![3400.0, 3485.0, 3489.55]);
    state.history_times.insert(
        "te".to_string(),
        vec![
            Utc.with_ymd_and_hms(2026, 12, 29, 10, 0, 0).unwrap(),
            Utc.with_ymd_and_hms(2026, 12, 30, 10, 0, 0).unwrap(),
            Utc.with_ymd_and_hms(2026, 12, 30, 11, 0, 0).unwrap(),
        ],
    );

    let output = render(&state, 120, 32);
    let stripped = strip_ansi(&output);
    assert!(stripped.contains("f range"));
    assert!(stripped.contains("1D"));
    assert!(stripped.contains("5D"));
    assert!(stripped.contains("10D"));
    assert!(stripped.contains("30D"));
    assert!(stripped.contains("60D"));
    assert!(stripped.contains("MAX"));
    assert!(output.contains("\x1b[44m\x1b[1m 1D "));
    assert!(stripped.contains("2 samples"));
    assert!(stripped.contains("min 3.485"));
    assert!(stripped.contains("max 3.489,55"));
    assert!(!stripped.contains("min 3.400"));

    state.zoom_level = 1;
    let zoomed = strip_ansi(&render(&state, 120, 32));
    assert!(zoomed.contains("2 samples"));
    assert!(zoomed.contains("zoom ×2"));

    state.zoom_level = 0;
    state.range = TimeRange::All;
    let all_output = strip_ansi(&render(&state, 120, 32));
    assert!(all_output.contains("3 samples"));
    assert!(all_output.contains("min 3.400"));
    assert!(all_output.contains("29/12"));
}

#[test]
fn view_fits_terminal_dimensions_and_shows_chart() {
    for (width, height) in [(80usize, 24usize), (40, 15)] {
        let output = render(&sample_state(), width, height);
        let lines: Vec<&str> = output.split('\n').collect();
        assert!(lines.len() <= height);
        for line in lines {
            let stripped = strip_ansi(line);
            assert!(
                stripped.chars().count() <= width,
                "line too wide: {stripped:?}"
            );
        }
    }
    let output = render(&sample_state(), 80, 24);
    assert!(strip_ansi(&output).contains("History · TradingEconomics"));
    assert!(strip_ansi(&output).contains("filter: last 2 h"));
    assert!(strip_ansi(&output).contains("4.010"));
    assert!(strip_ansi(&output).contains("←→ point"));
    assert!(strip_ansi(&output).contains("↑↓ zoom"));

    let mut state = sample_state();
    let base = Utc.with_ymd_and_hms(2026, 12, 30, 10, 0, 0).unwrap();
    state
        .history
        .insert("te".to_string(), vec![3480.0, 3485.0, 3489.55, 3475.0]);
    state.history_times.insert(
        "te".to_string(),
        vec![
            base,
            base + Duration::minutes(15),
            base + Duration::minutes(30),
            base + Duration::minutes(45),
        ],
    );
    state.selected_index = Some(1);
    state.zoom_level = 1;
    let output = strip_ansi(&render(&state, 120, 32));
    assert!(output.contains("selected"));
    assert!(output.contains("3.485"));
    assert!(output.contains("2/4"));
    assert!(output.contains("zoom ×2"));
    assert!(output.contains("2 samples"));
}

#[test]
fn view_highlights_selected_point_and_shows_time_on_x_axis() {
    let mut state = sample_state();
    let base = Utc.with_ymd_and_hms(2026, 12, 30, 10, 0, 0).unwrap();
    state.history.insert(
        "te".to_string(),
        (0..6).map(|i| 3480.0 + i as f64).collect(),
    );
    state.history_times.insert(
        "te".to_string(),
        (0..6).map(|i| base + Duration::minutes(i * 10)).collect(),
    );
    state.selected_index = Some(2);
    state.zoom_level = 0;
    let output = render(&state, 100, 30);
    assert!(output.contains("\x1b[33m█"));
    let stripped = strip_ansi(&output);
    let axis = stripped
        .lines()
        .find(|line| line.contains("└─") && line.chars().any(|ch| ch.is_ascii_digit()))
        .expect("x-axis line");
    let local_time = |minutes: i64| {
        (base + Duration::minutes(minutes))
            .with_timezone(&chrono::Local)
            .format("%H:%M")
            .to_string()
    };
    assert!(axis.contains(&local_time(0)));
    assert!(axis.contains(&local_time(20)));
    assert!(axis.contains(&local_time(50)));
}

#[test]
fn view_stats_follow_selected_google_source() {
    let mut state = sample_state();
    let now = Utc::now();
    state.sources.push("google".to_string());
    state
        .history
        .insert("google".to_string(), vec![4015.0, 4020.0]);
    state
        .history_times
        .insert("google".to_string(), vec![now - Duration::minutes(1), now]);
    state.snapshots.insert(
        "google".to_string(),
        RateResult {
            source: "google".to_string(),
            rate: Some(4020.0),
            fetched_at: now,
            error: None,
        },
    );
    state.selected = "google".to_string();
    let output = strip_ansi(&render(&state, 120, 32));
    assert!(output.contains("vs Google"));
    assert!(output.contains("Google 402.000 COP"));
    assert!(!output.contains("vs TE"));
    let compact = strip_ansi(&render(&state, 80, 24));
    assert!(compact.contains("vs Google"));
    assert!(compact.contains("Google 402.000 COP"));

    state.selected = "trm".to_string();
    let output = strip_ansi(&render(&state, 120, 32));
    assert!(output.contains("vs TE"));
    assert!(output.contains("TE 401.000 COP"));
}

#[test]
fn i18n_english_default_and_spanish_override() {
    assert_eq!(t(Language::En, "waiting_data", &[]), "waiting for data...");
    assert_eq!(t(Language::Es, "waiting_data", &[]), "esperando datos...");
    assert_eq!(
        t(Language::Es, "history_chart", &[("label", "TRM")]),
        "Historial · TRM"
    );
    assert_eq!(
        t(
            Language::En,
            "difference",
            &[("source", "Google"), ("amount", "1 COP")]
        ),
        "TRM vs Google difference: 1 COP"
    );
}

#[test]
fn health_parses_ps_output() {
    let parsed = parse_ps("  01:02:03  2048  1.5  dollartoday --async-worker\n").unwrap();
    assert_eq!(parsed.uptime, "01:02:03");
    assert_eq!(parsed.rss_kb, 2048);
    assert_eq!(parsed.cpu_percent, 1.5);
    assert_eq!(parsed.command, "dollartoday --async-worker");
    assert!(parse_ps("").is_none());
}

#[test]
fn async_control_removes_stale_pid() {
    let dir = tempdir().unwrap();
    let control = AsyncControl::new(dir.path());
    assert_eq!(control.running_pid(), None);
    assert_eq!(control.stop().unwrap(), None);
    std::fs::write(control.pid_path(), "99999999\n").unwrap();
    assert_eq!(control.running_pid(), None);
    std::fs::write(control.pid_path(), format!("{}\n", std::process::id())).unwrap();
    assert_eq!(control.running_pid(), None);
    assert_eq!(control.stop().unwrap(), None);
    assert!(!control.pid_path().exists());
}

#[test]
fn cli_options_and_validation() {
    let options = Options::parse(&["--once", "--source=te", "--no-store", "--hours", "2"]).unwrap();
    assert!(options.once);
    assert_eq!(options.interval, 300.0);
    assert_eq!(options.source.as_deref(), Some("te"));
    assert!(options.no_store);
    assert_eq!(options.hours, Some(2));
    assert!(Options::parse(&["--unknown"]).is_err());
    assert!(Options::parse(&["--rate"]).is_err());

    let cli = Cli::with_registry(Arc::new(FakeSource));
    let error = cli
        .run(vec!["--rate".to_string(), "4000".to_string()])
        .unwrap_err();
    assert!(error.to_string().contains("--rate requires --compare"));
    let error = cli
        .run(vec!["--compare".to_string(), "trm".to_string()])
        .unwrap_err();
    assert!(error.to_string().contains("--compare trm requires --rate"));
    let error = cli
        .run(vec![
            "--once".to_string(),
            "--source".to_string(),
            "nope".to_string(),
        ])
        .unwrap_err();
    assert!(error.to_string().contains("Unknown source"));
    cli.run(vec![
        "--once".to_string(),
        "--source".to_string(),
        "te".to_string(),
        "--no-store".to_string(),
    ])
    .unwrap();
    cli.run(vec![
        "--compare".to_string(),
        "trm".to_string(),
        "--rate".to_string(),
        "4000".to_string(),
        "--no-store".to_string(),
    ])
    .unwrap();
}

fn rate_result(source: &str, rate: f64) -> RateResult {
    RateResult {
        source: source.to_string(),
        rate: Some(rate),
        fetched_at: Utc::now(),
        error: None,
    }
}

#[test]
fn update_alert_prompt_validates_saves_and_cancels() {
    let state = State::initial(
        60.0,
        "te".to_string(),
        vec!["te".to_string(), "trm".to_string()],
        None,
        Language::En,
    );
    assert_eq!(state.alert_threshold, None);
    assert!(state.alert_armed);
    assert_eq!(state.alert_input, None);

    let mut state = update(state, Message::Key('a'));
    assert_eq!(state.alert_input.as_deref(), Some(""));
    for ch in "3500".chars() {
        state = update(state, Message::Key(ch));
    }
    state = update(state, Message::Key('s'));
    assert_eq!(state.alert_input.as_deref(), Some("3500"));
    assert_eq!(state.selected, "te");
    state = update(state, Message::Key('\r'));
    assert_eq!(state.alert_input, None);
    assert_eq!(state.alert_threshold, Some(3500.0));
    assert!(state.alert_armed);

    let mut state = update(state, Message::Key('a'));
    for ch in "12..".chars() {
        state = update(state, Message::Key(ch));
    }
    state = update(state, Message::Key('\r'));
    assert_eq!(state.alert_input.as_deref(), Some("12.."));
    assert!(state.alert_invalid);
    state = update(state, Message::Key('\u{7f}'));
    state = update(state, Message::Key('\u{7f}'));
    assert_eq!(state.alert_input.as_deref(), Some("12"));
    assert!(!state.alert_invalid);
    state = update(state, Message::Key('\r'));
    assert_eq!(state.alert_threshold, Some(12.0));

    let mut state = update(state, Message::Key('a'));
    state = update(state, Message::Key('9'));
    state = update(state, Message::Key('\u{1b}'));
    assert_eq!(state.alert_input, None);
    assert_eq!(state.alert_threshold, Some(12.0));

    let mut state = update(state, Message::Key('a'));
    state = update(state, Message::Key('3'));
    state = update(state, Message::Key(','));
    state = update(state, Message::Key('5'));
    state = update(state, Message::Key('\r'));
    assert_eq!(state.alert_threshold, Some(3.5));

    let mut state = update(state, Message::Key('a'));
    state = update(state, Message::Key('\r'));
    assert_eq!(state.alert_threshold, None);
    assert!(state.alert_armed);
}

#[test]
fn update_alert_fires_on_crossing_and_rearms() {
    let mut state = State::initial(
        60.0,
        "te".to_string(),
        vec!["te".to_string(), "trm".to_string()],
        None,
        Language::En,
    );
    state.alert_threshold = Some(3500.0);

    state = update(
        state,
        Message::Fetched(vec![rate_result("te", 3400.0), rate_result("trm", 3400.0)]),
    );
    assert!(state.alert_armed);
    assert_eq!(state.alert_notice, None);

    state = update(
        state,
        Message::Fetched(vec![rate_result("te", 3500.0), rate_result("trm", 4000.0)]),
    );
    assert!(!state.alert_armed);
    let notice = state.alert_notice.clone().unwrap();
    assert_eq!(notice.source, "te");
    assert_eq!(notice.rate, 3500.0);
    assert_eq!(notice.threshold, 3500.0);

    state = update(
        state,
        Message::Fetched(vec![rate_result("te", 3600.0), rate_result("trm", 3600.0)]),
    );
    assert!(!state.alert_armed);
    assert_eq!(state.alert_notice, None);

    state = update(
        state,
        Message::Fetched(vec![rate_result("te", 3400.0), rate_result("trm", 3400.0)]),
    );
    assert!(state.alert_armed);

    state = update(
        state,
        Message::Fetched(vec![rate_result("te", 3550.0), rate_result("trm", 3550.0)]),
    );
    assert!(!state.alert_armed);
    assert_eq!(state.alert_notice.as_ref().unwrap().rate, 3550.0);
}

#[test]
fn update_alert_uses_selected_source_only() {
    let mut state = State::initial(
        60.0,
        "te".to_string(),
        vec!["te".to_string(), "trm".to_string()],
        None,
        Language::En,
    );
    state.alert_threshold = Some(3500.0);
    state = update(
        state,
        Message::Fetched(vec![rate_result("te", 3400.0), rate_result("trm", 3400.0)]),
    );
    state = update(
        state,
        Message::Fetched(vec![rate_result("te", 3410.0), rate_result("trm", 4000.0)]),
    );
    assert!(state.alert_armed);
    assert_eq!(state.alert_notice, None);
}

#[test]
fn view_renders_alert_threshold_prompt_and_notice() {
    let mut state = sample_state();
    state.alert_threshold = Some(3500.0);
    let output = render(&state, 120, 32);
    let stripped = strip_ansi(&output);
    assert!(stripped.contains("a alert"));
    assert!(stripped.contains("alert ≥ 3.500 COP"));

    state.alert_input = Some("3499".to_string());
    state.alert_invalid = true;
    let output = strip_ansi(&render(&state, 120, 32));
    assert!(output.contains("alert threshold COP (empty disables): 3499_"));
    assert!(output.contains("invalid threshold"));

    state.alert_input = None;
    state.alert_invalid = false;
    state.alert_notice = Some(AlertNotice {
        source: "te".to_string(),
        rate: 3510.0,
        threshold: 3500.0,
    });
    let output = render(&state, 120, 32);
    let stripped = strip_ansi(&output);
    assert!(stripped.contains("ALERT: TradingEconomics 3.510 COP ≥ 3.500 COP"));
    assert!(output.contains("\x1b[48;5;52m"));

    state.language = Language::Es;
    state.alert_notice = None;
    state.alert_input = Some(String::new());
    let output = strip_ansi(&render(&state, 120, 32));
    assert!(output.contains("umbral de alerta COP (vacío desactiva): _"));
    assert!(output.contains("a alerta"));
}

#[test]
fn alert_store_persists_threshold_and_armed_state() {
    let dir = tempdir().unwrap();
    let path = dir.path().join("nested").join("alert.json");
    let store = AlertStore::new(&path);
    assert_eq!(store.load(), AlertConfig::default());

    store
        .save(&AlertConfig {
            threshold: Some(3500.0),
            armed: false,
        })
        .unwrap();
    assert_eq!(
        store.load(),
        AlertConfig {
            threshold: Some(3500.0),
            armed: false,
        }
    );

    store
        .save(&AlertConfig {
            threshold: None,
            armed: false,
        })
        .unwrap();
    assert_eq!(store.load(), AlertConfig::default());

    std::fs::write(&path, "{not-json").unwrap();
    assert_eq!(store.load(), AlertConfig::default());
}

fn strip_ansi(text: &str) -> String {
    let mut out = String::new();
    let mut chars = text.chars().peekable();
    while let Some(ch) = chars.next() {
        if ch == '\x1b' {
            if chars.peek() == Some(&'[') {
                chars.next();
                for next in chars.by_ref() {
                    if next.is_ascii_alphabetic() {
                        break;
                    }
                }
            }
        } else {
            out.push(ch);
        }
    }
    out
}
