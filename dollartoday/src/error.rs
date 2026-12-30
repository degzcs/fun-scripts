use std::fmt;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DollarTodayError {
    Http(String),
    Parse(String),
    UnknownSource(String),
    Message(String),
}

impl DollarTodayError {
    pub fn parse_rate() -> Self {
        Self::Parse("Could not parse the USD/COP rate".to_string())
    }
}

impl fmt::Display for DollarTodayError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Http(message) | Self::Parse(message) | Self::UnknownSource(message) => {
                write!(f, "{message}")
            }
            Self::Message(message) => write!(f, "{message}"),
        }
    }
}

impl std::error::Error for DollarTodayError {}
