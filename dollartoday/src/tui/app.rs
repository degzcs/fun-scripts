use crate::i18n::t;
use crate::rate_provider::FetchProvider;
use crate::rate_repository::RateRepository;
use crate::tui::alert_store::{AlertConfig, AlertStore};
use crate::tui::messages::Message;
use crate::tui::screen::{Input, Screen};
use crate::tui::state::State;
use crate::tui::update::update;
use crate::tui::view::{render, source_label};
use std::process::{Command, Stdio};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::Arc;
use std::thread;
use std::time::Duration;

enum WorkerCommand {
    Refresh,
}

pub struct App {
    provider: Arc<dyn FetchProvider>,
    repository: Option<Arc<RateRepository>>,
    sources: Vec<String>,
    interval: f64,
    state: State,
    alert_store: AlertStore,
    alert_config: AlertConfig,
}

impl App {
    pub fn new(
        provider: Arc<dyn FetchProvider>,
        repository: Option<Arc<RateRepository>>,
        mut state: State,
        alert_store: AlertStore,
    ) -> Self {
        let alert_config = alert_store.load();
        state.alert_threshold = alert_config.threshold;
        state.alert_armed = alert_config.armed;
        let sources = state.sources.clone();
        let interval = state.interval;
        Self {
            provider,
            repository,
            sources,
            interval,
            state,
            alert_store,
            alert_config,
        }
    }

    pub fn run(mut self) -> Result<(), String> {
        let screen = Screen::new()?;
        let (result_tx, result_rx): (Sender<Message>, Receiver<Message>) = mpsc::channel();
        let (command_tx, command_rx): (Sender<WorkerCommand>, Receiver<WorkerCommand>) =
            mpsc::channel();
        let provider = self.provider.clone();
        let sources = self.sources.clone();
        let interval = self.interval;
        thread::spawn(move || loop {
            let _ = result_tx.send(Message::FetchStarted);
            let sources_copy = sources.clone();
            let results = provider.fetch(&sources_copy);
            let _ = result_tx.send(Message::Fetched(results));
            match command_rx.recv_timeout(Duration::from_secs_f64(interval.max(0.05))) {
                Ok(WorkerCommand::Refresh) => continue,
                Err(RecvTimeoutError::Timeout) => continue,
                Err(RecvTimeoutError::Disconnected) => break,
            }
        });

        self.reload_stats();
        self.draw(&screen)?;

        while !self.state.quit {
            if let Some(input) = screen.read_input(Duration::from_millis(100)) {
                match input {
                    Input::Key(ch) => {
                        let editing = self.state.alert_input.is_some();
                        if (ch == 'r' || ch == 'R') && !editing {
                            let _ = command_tx.send(WorkerCommand::Refresh);
                        }
                        self.apply(Message::Key(ch), &screen);
                        if (ch == 'g' || ch == 'G') && !editing {
                            self.reload_stats();
                        }
                    }
                    Input::Left => self.apply(Message::MoveSelection(-1), &screen),
                    Input::Right => self.apply(Message::MoveSelection(1), &screen),
                    Input::Up => self.apply(Message::Zoom(1), &screen),
                    Input::Down => self.apply(Message::Zoom(-1), &screen),
                    Input::Resize => {}
                }
                self.draw(&screen)?;
            }
            while let Ok(message) = result_rx.try_recv() {
                let is_fetched = matches!(message, Message::Fetched(_));
                self.apply(message, &screen);
                if is_fetched {
                    self.reload_stats();
                }
                self.draw(&screen)?;
            }
        }
        Ok(())
    }

    fn apply(&mut self, message: Message, screen: &Screen) {
        let before = self.state.clone();
        self.state = update(self.state.clone(), message);
        self.sync_alert_state(&before, screen);
    }

    fn sync_alert_state(&mut self, before: &State, screen: &Screen) {
        let config = AlertConfig {
            threshold: self.state.alert_threshold,
            armed: self.state.alert_armed,
        };
        if config != self.alert_config {
            let _ = self.alert_store.save(&config);
            self.alert_config = config;
        }
        if before.alert_armed && !self.state.alert_armed {
            if let Some(notice) = &self.state.alert_notice {
                screen.bell();
                let source = source_label(&notice.source);
                let title = t(self.state.language, "alert_notification_title", &[]);
                let rate = crate::formatter::format_cop(notice.rate, 2);
                let threshold = crate::formatter::format_cop(notice.threshold, 2);
                let body = t(
                    self.state.language,
                    "alert_notification_body",
                    &[
                        ("source", &source),
                        ("rate", &rate),
                        ("threshold", &threshold),
                    ],
                );
                send_system_notification(&title, &body);
            }
        }
    }

    fn reload_stats(&mut self) {
        if let Some(repository) = &self.repository {
            let group = self.state.growth_group.clone();
            let stats = repository.stats(group, 7);
            self.state = update(self.state.clone(), Message::DbStats(stats));
        }
    }

    fn draw(&self, screen: &Screen) -> Result<(), String> {
        let (width, height) = Screen::size();
        let frame = render(&self.state, width, height);
        screen.draw(&frame)
    }
}

fn send_system_notification(title: &str, body: &str) {
    if !cfg!(target_os = "macos") {
        return;
    }
    let escape = |text: &str| text.replace('\\', "\\\\").replace('"', "\\\"");
    let script = format!(
        "display notification \"{}\" with title \"{}\"",
        escape(body),
        escape(title)
    );
    if let Ok(mut child) = Command::new("osascript")
        .arg("-e")
        .arg(script)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        thread::spawn(move || {
            let _ = child.wait();
        });
    }
}
