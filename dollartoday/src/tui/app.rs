use crate::rate_provider::FetchProvider;
use crate::rate_repository::RateRepository;
use crate::tui::messages::Message;
use crate::tui::screen::{Input, Screen};
use crate::tui::state::State;
use crate::tui::update::update;
use crate::tui::view::render;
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
}

impl App {
    pub fn new(
        provider: Arc<dyn FetchProvider>,
        repository: Option<Arc<RateRepository>>,
        state: State,
    ) -> Self {
        let sources = state.sources.clone();
        let interval = state.interval;
        Self {
            provider,
            repository,
            sources,
            interval,
            state,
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
                        if ch == 'r' || ch == 'R' {
                            let _ = command_tx.send(WorkerCommand::Refresh);
                        }
                        if ch == 'g' || ch == 'G' {
                            self.state = update(self.state.clone(), Message::Key(ch));
                            self.reload_stats();
                        } else {
                            self.state = update(self.state.clone(), Message::Key(ch));
                        }
                    }
                    Input::Left => {
                        self.state = update(self.state.clone(), Message::MoveSelection(-1));
                    }
                    Input::Right => {
                        self.state = update(self.state.clone(), Message::MoveSelection(1));
                    }
                    Input::Up => {
                        self.state = update(self.state.clone(), Message::Zoom(1));
                    }
                    Input::Down => {
                        self.state = update(self.state.clone(), Message::Zoom(-1));
                    }
                    Input::Resize => {}
                }
                self.draw(&screen)?;
            }
            while let Ok(message) = result_rx.try_recv() {
                let is_fetched = matches!(message, Message::Fetched(_));
                self.state = update(self.state.clone(), message);
                if is_fetched {
                    self.reload_stats();
                }
                self.draw(&screen)?;
            }
        }
        Ok(())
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
