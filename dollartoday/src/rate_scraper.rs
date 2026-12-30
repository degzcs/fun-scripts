use crate::error::DollarTodayError;

pub trait RateScraper: Send + Sync {
    fn label(&self) -> String;
    fn fetch(&self) -> Result<f64, DollarTodayError>;
}

pub fn parse_number(text: Option<&str>) -> Result<f64, DollarTodayError> {
    let text = text.ok_or_else(DollarTodayError::parse_rate)?;
    let compact = text.trim().replace(',', "");
    let value: f64 = compact
        .parse()
        .map_err(|_| DollarTodayError::parse_rate())?;
    if value.is_finite() {
        Ok(value)
    } else {
        Err(DollarTodayError::parse_rate())
    }
}
