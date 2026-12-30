pub fn format_number(number: f64, decimals: usize) -> String {
    if number == number.trunc() {
        format!("{}", number.trunc() as i64)
    } else {
        let rounded = format!("{number:.decimals$}");
        rounded
            .trim_end_matches('0')
            .trim_end_matches('.')
            .to_string()
    }
}

pub fn format_cop(number: f64, decimals: usize) -> String {
    let sign = if number < 0.0 { "-" } else { "" };
    let rounded = format!("{:.*}", decimals, number.abs());
    let (integer, fraction) = rounded.split_once('.').unwrap_or((&rounded, ""));
    let grouped = group_thousands(integer);
    let fraction = fraction.trim_end_matches('0');
    if fraction.is_empty() {
        format!("{sign}{grouped}")
    } else {
        format!("{sign}{grouped},{fraction}")
    }
}

pub fn signed_number(number: f64, decimals: usize) -> String {
    let sign = if number < 0.0 { '-' } else { '+' };
    let value = format!("{:.*}", decimals, number.abs()).replace('.', ",");
    format!("{sign}{value}")
}

pub fn format_bytes(bytes: u64) -> String {
    if bytes == 0 {
        return "0 B".to_string();
    }
    if bytes < 1024 {
        return format!("{bytes} B");
    }
    if bytes < 1024 * 1024 {
        return format!("{:.1} KB", bytes as f64 / 1024.0).replace('.', ",");
    }
    format!("{:.1} MB", bytes as f64 / (1024.0 * 1024.0)).replace('.', ",")
}

fn group_thousands(integer: &str) -> String {
    let mut reversed = String::with_capacity(integer.len());
    for (index, ch) in integer.chars().rev().enumerate() {
        if index > 0 && index % 3 == 0 {
            reversed.push('.');
        }
        reversed.push(ch);
    }
    reversed.chars().rev().collect()
}
