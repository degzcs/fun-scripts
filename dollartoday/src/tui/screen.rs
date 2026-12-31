use crossterm::cursor::{Hide, MoveTo, Show};
use crossterm::event::{self, Event, KeyCode, KeyEventKind, KeyModifiers};
use crossterm::execute;
use crossterm::terminal::{
    disable_raw_mode, enable_raw_mode, size, EnterAlternateScreen, LeaveAlternateScreen,
};
use std::io::{self, Write};
use std::time::Duration;

pub enum Input {
    Key(char),
    Left,
    Right,
    Up,
    Down,
    Resize,
}

pub struct Screen {
    active: bool,
}

impl Screen {
    pub fn new() -> Result<Self, String> {
        enable_raw_mode().map_err(|err| err.to_string())?;
        execute!(io::stdout(), EnterAlternateScreen, Hide).map_err(|err| err.to_string())?;
        Ok(Self { active: true })
    }

    pub fn size() -> (usize, usize) {
        size()
            .map(|(w, h)| (w as usize, h as usize))
            .unwrap_or((80, 24))
    }

    pub fn draw(&self, text: &str) -> Result<(), String> {
        let (_, height) = Self::size();
        let rendered = text.replace('\n', "\r\n");
        let mut stdout = io::stdout();
        execute!(stdout, MoveTo(0, 0)).map_err(|err| err.to_string())?;
        let lines = rendered.lines().count();
        write!(stdout, "{rendered}").map_err(|err| err.to_string())?;
        if lines < height {
            write!(stdout, "\x1b[0J").map_err(|err| err.to_string())?;
        }
        stdout.flush().map_err(|err| err.to_string())
    }

    pub fn bell(&self) {
        let mut stdout = io::stdout();
        let _ = write!(stdout, "\x07");
        let _ = stdout.flush();
    }

    pub fn read_input(&self, timeout: Duration) -> Option<Input> {
        if !event::poll(timeout).ok()? {
            return None;
        }
        match event::read().ok()? {
            Event::Resize(_, _) => Some(Input::Resize),
            Event::Key(key) if key.kind == KeyEventKind::Press => {
                let ctrl_c =
                    key.code == KeyCode::Char('c') && key.modifiers.contains(KeyModifiers::CONTROL);
                if ctrl_c {
                    Some(Input::Key('\u{3}'))
                } else {
                    match key.code {
                        KeyCode::Char(ch) => Some(Input::Key(ch)),
                        KeyCode::Left => Some(Input::Left),
                        KeyCode::Right => Some(Input::Right),
                        KeyCode::Up => Some(Input::Up),
                        KeyCode::Down => Some(Input::Down),
                        KeyCode::Esc => Some(Input::Key('\u{1b}')),
                        KeyCode::Enter => Some(Input::Key('\r')),
                        KeyCode::Backspace => Some(Input::Key('\u{7f}')),
                        _ => None,
                    }
                }
            }
            _ => None,
        }
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        if self.active {
            let _ = disable_raw_mode();
            let _ = execute!(io::stdout(), Show, LeaveAlternateScreen);
        }
    }
}
