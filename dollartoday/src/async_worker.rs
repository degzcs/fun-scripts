use crate::rate_provider::{FetchProvider, PersistingProvider, RateProvider};
use crate::rate_repository::RateRepository;
use crate::source_registry::SourceRegistry;
use signal_hook::consts::signal::{SIGINT, SIGTERM};
use signal_hook::flag;
use std::fs::OpenOptions;
use std::io::Write;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

pub fn run(interval: f64, db_path: &str) -> Result<(), String> {
    let terminated = Arc::new(AtomicBool::new(false));
    flag::register(SIGTERM, terminated.clone()).map_err(|err| err.to_string())?;
    flag::register(SIGINT, terminated.clone()).map_err(|err| err.to_string())?;
    let repository = Arc::new(RateRepository::new(db_path)?);
    let registry = Arc::new(SourceRegistry::default_http());
    let provider: Arc<dyn FetchProvider> = Arc::new(PersistingProvider::new(
        Box::new(RateProvider::new(registry)),
        repository,
    ));
    let sources = vec!["te".to_string(), "trm".to_string()];
    log(format!(
        "async collector started pid={} interval={}s",
        std::process::id(),
        interval
    ));
    while !terminated.load(Ordering::Relaxed) {
        let results = provider.fetch(&sources);
        for result in results {
            match (result.rate, result.error) {
                (Some(rate), None) => log(format!("{} = {}", result.source, rate)),
                (_, Some(error)) => log(format!("{} error: {}", result.source, error)),
                _ => {}
            }
        }
        let deadline = std::time::Instant::now() + Duration::from_secs_f64(interval.max(0.01));
        while std::time::Instant::now() < deadline && !terminated.load(Ordering::Relaxed) {
            thread::sleep(Duration::from_millis(100));
        }
    }
    log("async collector stopped".to_string());
    Ok(())
}

fn log(message: String) {
    println!(
        "{} {}",
        chrono::Utc::now().format("%Y-%m-%dT%H:%M:%SZ"),
        message
    );
    let _ = std::io::stdout().flush();
    if let Some(path) = std::env::var_os("DOLLARTODAY_RUN_DIR") {
        let log_path = std::path::PathBuf::from(path).join("dollartoday.log");
        if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(log_path) {
            let _ = writeln!(
                file,
                "{} {}",
                chrono::Utc::now().format("%Y-%m-%dT%H:%M:%SZ"),
                message
            );
        }
    }
}
