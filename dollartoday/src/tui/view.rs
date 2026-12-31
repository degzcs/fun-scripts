use crate::formatter::{format_bytes, format_cop, signed_number};
use crate::i18n::{t, Language};
use crate::rate_repository::{DbStats, GrowthGroup};
use crate::tui::chart::{braille, sparkline};
use crate::tui::state::State;
use crate::tui::time_range;
use chrono::{DateTime, Local, Utc};

const RESET: &str = "\x1b[0m";
const BOLD: &str = "\x1b[1m";
const DIM: &str = "\x1b[2m";
const CYAN: &str = "\x1b[36m";
const GREEN: &str = "\x1b[32m";
const RED: &str = "\x1b[31m";
const YELLOW: &str = "\x1b[33m";
const GRAY: &str = "\x1b[90m";
const HEADER_BG: &str = "\x1b[44m";
const ALERT_BG: &str = "\x1b[48;5;52m";
const GREEN_BG: &str = "\x1b[42m";
const DIM_BG: &str = "\x1b[40m";

pub fn render(state: &State, width: usize, height: usize) -> String {
    let width = width.max(20);
    let height = height.max(5);
    let mut lines: Vec<String> = Vec::new();
    lines.push(header(state, width));

    let keys: Vec<String> = state
        .sources
        .iter()
        .filter(|key| state.snapshots.contains_key(*key))
        .cloned()
        .collect();
    let keys = if keys.is_empty() {
        state.sources.clone()
    } else {
        keys
    };

    if width >= 76 && keys.len() > 1 {
        let max_columns = if keys.len() >= 3 { 3 } else { 2 };
        for row in keys.chunks(max_columns) {
            if row.len() == 1 {
                for line in card(&row[0], state, width) {
                    lines.push(line);
                }
                continue;
            }
            let columns = row.len();
            let gaps = 3 * (columns - 1);
            let base_width = (width - gaps) / columns;
            let cards: Vec<Vec<String>> = row
                .iter()
                .enumerate()
                .map(|(index, key)| {
                    let card_width = if index + 1 == columns {
                        width - base_width * (columns - 1) - gaps
                    } else {
                        base_width
                    };
                    card(key, state, card_width)
                })
                .collect();
            let height = cards.first().map(Vec::len).unwrap_or(0);
            for index in 0..height {
                let line = cards
                    .iter()
                    .map(|item| item.get(index).cloned().unwrap_or_default())
                    .collect::<Vec<_>>()
                    .join("   ");
                lines.push(line);
            }
        }
    } else {
        for key in &keys {
            for line in card(key, state, width) {
                lines.push(line);
            }
        }
    }

    lines.push(aggregate(&keys, state, width));

    let db_lines = state
        .db_stats
        .as_ref()
        .map(|stats| db_section(stats, width, state.language))
        .unwrap_or_default();
    let chart_height = height
        .saturating_sub(lines.len() + db_lines.len() + 6)
        .max(2);

    let selected = state.selected.clone();
    let full_values: Vec<f64> = state.history.get(&selected).cloned().unwrap_or_default();
    let full_times: Vec<DateTime<Utc>> = state
        .history_times
        .get(&selected)
        .filter(|history_times| history_times.len() == full_values.len())
        .cloned()
        .unwrap_or_default();
    let (values, times, selection) = chart_window(state, &full_values, &full_times);
    let title = chart_title(state, &selected, &values, width);
    let selection_text = selection
        .as_ref()
        .and_then(|info| selection_line(state, info, width));
    let plot_height = if selection_text.is_some() {
        chart_height.saturating_sub(1).max(2)
    } else {
        chart_height
    };
    let chart_lines = chart_lines(
        state,
        &selected,
        &values,
        &times,
        selection.as_ref(),
        width,
        plot_height,
    );
    let mut chart_block = vec![range_bar(state), title];
    if let Some(line) = selection_text {
        chart_block.push(line);
    }
    chart_block.extend(chart_lines);
    lines.extend(chart_block);

    lines.extend(db_lines);
    lines.push(String::new());
    lines.push(conversions(state));
    lines.push(footer(state, &keys));

    let joined = lines
        .into_iter()
        .take(height)
        .map(|line| pad(&truncate(&line, width), width))
        .collect::<Vec<_>>()
        .join("\n");
    format!("{joined}{RESET}")
}

fn header(state: &State, width: usize) -> String {
    let left = format!("{BOLD}  DollarToday  Colombia · USD → COP  {RESET}");
    let interval = if state.interval >= 60.0 && state.interval % 60.0 == 0.0 {
        format!("{}m", (state.interval / 60.0) as i64)
    } else if state.interval == state.interval.trunc() {
        format!("{}s", state.interval as i64)
    } else {
        format!("{:.1}s", state.interval).replace('.', ",")
    };
    let controls = t(
        state.language,
        "header_controls",
        &[("interval", &interval)],
    );
    let right = format!("{DIM}{controls}{RESET} ");
    let gap = width
        .saturating_sub(visible_length(&left) + visible_length(&right))
        .max(1);
    let content = format!("{left}{}{right}", " ".repeat(gap));
    let background = if state.alert_notice.is_some() {
        ALERT_BG
    } else {
        HEADER_BG
    };
    format!("{background}{BOLD}{}{RESET}", truncate(&content, width))
}

fn card(key: &str, state: &State, width: usize) -> Vec<String> {
    let snapshot = state.snapshots.get(key);
    let history = state.history.get(key).map(Vec::as_slice).unwrap_or(&[]);
    let label = source_label(key);
    let active = key == state.selected;
    let color = if active { CYAN } else { DIM };
    let title = format!(" {label} ");
    let border = if active { color } else { GRAY };
    let inner = width.saturating_sub(2);
    let top_dashes = inner.saturating_sub(visible_length(&title) + 1);
    let top = format!(
        "{border}┌─{color}{BOLD}{title}{RESET}{border}{}┐{RESET}",
        "─".repeat(top_dashes)
    );
    let bottom = format!("{border}└{}┘{RESET}", "─".repeat(inner));
    let value = match snapshot.and_then(|item| item.rate) {
        Some(rate) => format!("{BOLD}{}{RESET} {color}COP{RESET}", format_cop(rate, 2)),
        None => "—".to_string(),
    };
    let value_line = format!("{border}│{RESET} {value}");
    let spark = sparkline(history, Some(width.saturating_sub(6)));
    let spark_line = format!("{border}│{RESET} {color}{spark}{RESET}");
    let mut detail = match snapshot {
        Some(snapshot) if snapshot.error.is_some() => {
            format!(
                "{RED}error: {}{RESET}",
                snapshot.error.as_deref().unwrap_or("")
            )
        }
        Some(snapshot) => {
            let text = if history.len() >= 2 {
                let previous = history[history.len() - 2];
                let current = history[history.len() - 1];
                let change = current - previous;
                let percent = if previous == 0.0 {
                    0.0
                } else {
                    (change / previous) * 100.0
                };
                let arrow = if change >= 0.0 { "▲" } else { "▼" };
                let change_color = if change >= 0.0 { GREEN } else { RED };
                format!(
                    "{change_color}{arrow} {} ({}){RESET}",
                    signed_number(change, 2),
                    signed_number(percent, 2)
                )
            } else {
                format!("{DIM}{}{RESET}", t(state.language, "waiting_quotes", &[]))
            };
            let updated = format!(
                "{DIM}{}{RESET}",
                t(
                    state.language,
                    "updated_at",
                    &[(
                        "time",
                        &snapshot
                            .fetched_at
                            .with_timezone(&Local)
                            .format("%H:%M:%S")
                            .to_string()
                    )]
                )
            );
            format!("{text} {updated}")
        }
        None => format!("{DIM}{}{RESET}", t(state.language, "waiting_data", &[])),
    };
    if state.fetching {
        detail.push_str(&format!(
            " {DIM}{}{RESET}",
            t(state.language, "updating", &[])
        ));
    }
    let detail_line = format!("{border}│{RESET} {detail}");
    let conversion = match snapshot.and_then(|item| item.rate) {
        Some(rate) => format!(
            "{DIM}100 USD ≈{RESET} {CYAN}{} COP{RESET}",
            format_cop(rate * 100.0, 2)
        ),
        None => String::new(),
    };
    let conversion_line = format!("{border}│{RESET} {conversion}");
    let blank = format!("{border}│{RESET}");
    vec![
        top,
        value_line,
        spark_line,
        detail_line,
        blank.clone(),
        conversion_line,
        blank,
        bottom,
    ]
    .into_iter()
    .map(|line| pad(&truncate(&line, width), width))
    .collect()
}

pub(crate) fn source_label(key: &str) -> String {
    match key {
        "te" => "TradingEconomics".to_string(),
        "trm" => "TRM".to_string(),
        "google" => "Google".to_string(),
        other => other.to_string(),
    }
}

fn source_short_label(key: &str) -> &str {
    match key {
        "te" => "TE",
        "trm" => "TRM",
        "google" => "Google",
        other => other,
    }
}

fn aggregate(_keys: &[String], state: &State, width: usize) -> String {
    let counterpart = if state.selected == "trm" {
        "te"
    } else {
        state.selected.as_str()
    };
    let source = state.snapshots.get(counterpart).and_then(|item| item.rate);
    let trm = state.snapshots.get("trm").and_then(|item| item.rate);
    let content = match (source, trm) {
        (Some(source), Some(trm)) => {
            let difference = trm - source;
            let color = if difference >= 0.0 { GREEN } else { RED };
            let label = source_short_label(counterpart);
            format!(
                "{BOLD}1 USD = {} COP{RESET}  {color}{} COP vs {label}{RESET}  {DIM}TRM {} COP{RESET}",
                format_cop(source, 2),
                signed_number(difference, 2),
                format_cop(trm, 2)
            )
        }
        (Some(source), None) => {
            format!("{BOLD}1 USD = {} COP{RESET}", format_cop(source, 2))
        }
        (None, Some(trm)) => format!("{BOLD}1 USD = {} COP{RESET}", format_cop(trm, 2)),
        (None, None) => format!("{BOLD}{}{RESET}", t(state.language, "waiting_quotes", &[])),
    };
    let inner = width.saturating_sub(4);
    format!("  {}", truncate(&content, inner))
}

struct SelectionInfo {
    index: usize,
    total: usize,
    value: f64,
    time: Option<DateTime<Utc>>,
    window_index: usize,
}

fn range_bar(state: &State) -> String {
    let pills = time_range::VALUES
        .iter()
        .map(|range| {
            let label = format!(" {} ", range.label());
            if *range == state.range {
                format!("{HEADER_BG}{BOLD}{label}{RESET}")
            } else {
                format!("{DIM}{label}{RESET}")
            }
        })
        .collect::<Vec<_>>()
        .join(" ");
    let label = t(state.language, "range_label", &[]);
    format!(" {DIM}{label}{RESET}  {pills}")
}

fn chart_window(
    state: &State,
    values: &[f64],
    times: &[DateTime<Utc>],
) -> (Vec<f64>, Vec<DateTime<Utc>>, Option<SelectionInfo>) {
    if values.is_empty() {
        return (Vec::new(), Vec::new(), None);
    }
    let full_length = values.len();
    let aligned_times = times.len() == full_length;
    let range_start = if aligned_times {
        time_range::start_index(state.range, times)
    } else {
        0
    };
    let range_values = &values[range_start..];
    let range_times = if aligned_times {
        &times[range_start..]
    } else {
        &[]
    };
    let length = range_values.len();
    if length == 0 {
        return (Vec::new(), Vec::new(), None);
    }
    let window = if state.zoom_level == 0 {
        length
    } else {
        let divisor = 2f64.powi(state.zoom_level.min(20) as i32);
        ((length as f64 / divisor).ceil() as usize)
            .max(2)
            .min(length)
    };
    let center = state
        .selected_index
        .filter(|index| *index >= range_start && *index < full_length)
        .map(|index| index - range_start)
        .unwrap_or(length - 1);
    let start = if window >= length {
        0
    } else {
        center.saturating_sub(window / 2).min(length - window)
    };
    let finish = start + window;
    let slice_times = if aligned_times {
        range_times[start..finish].to_vec()
    } else {
        Vec::new()
    };
    let selection = SelectionInfo {
        index: center + 1,
        total: length,
        value: range_values[center],
        time: if aligned_times {
            range_times.get(center).copied()
        } else {
            None
        },
        window_index: center - start,
    };
    (
        range_values[start..finish].to_vec(),
        slice_times,
        Some(selection),
    )
}

fn chart_title(state: &State, source: &str, values: &[f64], width: usize) -> String {
    let label = source_label(source);
    let detail = if values.is_empty() {
        t(state.language, "chart_empty", &[("label", &label)])
    } else if values.len() == 1 {
        t(state.language, "chart_single", &[])
    } else {
        let min = values.iter().cloned().fold(f64::INFINITY, f64::min);
        let max = values.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
        t(
            state.language,
            "chart_multi",
            &[
                ("count", &values.len().to_string()),
                ("min", &format_cop(min, 2)),
                ("max", &format_cop(max, 2)),
            ],
        )
    };
    let history = t(state.language, "history_chart", &[("label", &label)]);
    let base = format!("{history}{detail}");
    let with_filter = |base_text: &str| {
        if let Some(filter) = &state.filter {
            t(
                state.language,
                "chart_filter",
                &[("base", base_text), ("filter", filter)],
            )
        } else {
            base_text.to_string()
        }
    };
    let max_width = width.saturating_sub(2);
    let mut title = with_filter(&base);
    if title.chars().count() > max_width && state.filter.is_some() && values.len() >= 2 {
        let count = values.len().to_string();
        let compact = format!(
            "{history}{}",
            t(state.language, "chart_count", &[("count", &count)])
        );
        title = with_filter(&compact);
    }
    format!("  {BOLD}{}{RESET}", truncate(&title, max_width))
}

fn selection_line(state: &State, selection: &SelectionInfo, width: usize) -> Option<String> {
    let time = selection
        .time
        .map(format_selected_time)
        .unwrap_or_else(|| "--:--:--".to_string());
    let mut summary = t(
        state.language,
        "selected_point",
        &[
            ("time", &time),
            ("rate", &format_cop(selection.value, 2)),
            ("index", &selection.index.to_string()),
            ("total", &selection.total.to_string()),
        ],
    );
    if state.zoom_level > 0 {
        let factor = 2usize.pow(state.zoom_level.min(20) as u32).to_string();
        summary.push_str(&format!(
            " · {}",
            t(state.language, "zoom_level", &[("factor", &factor)])
        ));
    }
    Some(format!(
        "  {DIM}{}{RESET}",
        truncate(&summary, width.saturating_sub(2))
    ))
}

fn format_selected_time(time: DateTime<Utc>) -> String {
    time.with_timezone(&Local)
        .format("%d/%m %H:%M:%S")
        .to_string()
}

fn chart_lines(
    state: &State,
    source: &str,
    values: &[f64],
    times: &[DateTime<Utc>],
    selection: Option<&SelectionInfo>,
    width: usize,
    height: usize,
) -> Vec<String> {
    let label_width = 8usize;
    let chart_width = width.saturating_sub(label_width + 4).max(4);
    let selected_col = selected_column(state, selection, values.len(), chart_width);
    let selected_snapshot = state.snapshots.get(source);
    let fresh = selected_snapshot
        .map(|snapshot| {
            (Utc::now() - snapshot.fetched_at).num_seconds() <= state.interval as i64 * 3
        })
        .unwrap_or(false);
    if values.is_empty() && fresh {
        let mut out = vec![];
        let total = height + 2;
        for _ in 0..total {
            out.push(format!(
                "  {DIM}{}{RESET}",
                pad(
                    &t(state.language, "collecting", &[]),
                    width.saturating_sub(2)
                )
            ));
        }
        return out;
    }
    let points = if values.is_empty() { 3 } else { values.len() };
    let min = values.iter().cloned().fold(f64::INFINITY, f64::min);
    let max = values.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
    let range = max - min;
    let rows = braille(values, chart_width, height);
    let axis_rows = [
        format_cop(max, 0),
        format_cop(min + range / 2.0, 0),
        format_cop(min, 0),
    ];
    let mut out = Vec::new();
    for (index, row) in rows.iter().enumerate() {
        let label = [0usize, height / 2, height - 1]
            .iter()
            .position(|value| *value == index)
            .map(|slot| pad(&axis_rows[slot], label_width))
            .unwrap_or_else(|| " ".repeat(label_width));
        let row = highlight_selected(row, selected_col);
        out.push(format!(
            "{GREEN}{label}{RESET} {DIM}│{RESET} {CYAN}{row}{RESET}"
        ));
    }
    let span = if times.len() >= 2 {
        lttb_span(times)
    } else {
        " ".repeat(chart_width)
    };
    let elapsed = if times.len() >= 2 {
        (times[times.len() - 1] - times[0]).num_seconds().abs()
    } else {
        0
    };
    let axis = overlay_selected_time(span, chart_width, elapsed, selected_col, selection);
    let _ = points;
    let base_x = format!("{GREEN}{}{RESET}", axis);
    out.push(format!(
        "{} {DIM}└─{RESET}{base_x}",
        " ".repeat(label_width)
    ));
    out
}

fn selected_column(
    state: &State,
    selection: Option<&SelectionInfo>,
    count: usize,
    chart_width: usize,
) -> Option<usize> {
    if state.selected_index.is_none() || count < 2 {
        return None;
    }
    let position = selection?.window_index;
    Some(((position * (chart_width - 1)) as f64 / (count - 1) as f64).round() as usize)
}

fn highlight_selected(row: &str, selected_col: Option<usize>) -> String {
    let Some(col) = selected_col else {
        return row.to_string();
    };
    let chars: Vec<char> = row.chars().collect();
    if col >= chars.len() {
        return row.to_string();
    }
    let mut out = String::new();
    for (index, ch) in chars.iter().enumerate() {
        if index == col {
            out.push_str(YELLOW);
            out.push('█');
            out.push_str(RESET);
            out.push_str(CYAN);
        } else {
            out.push(*ch);
        }
    }
    out
}

fn overlay_selected_time(
    span: String,
    chart_width: usize,
    elapsed: i64,
    selected_col: Option<usize>,
    selection: Option<&SelectionInfo>,
) -> String {
    let mut chars: Vec<char> = pad(&span, chart_width).chars().collect();
    let (Some(col), Some(time)) = (selected_col, selection.and_then(|info| info.time)) else {
        return chars.into_iter().collect();
    };
    let label = format_axis_time(time, elapsed);
    let label_chars: Vec<char> = label.chars().collect();
    if label_chars.len() > chart_width {
        return chars.into_iter().collect();
    }
    let max_start = chart_width - label_chars.len();
    let start =
        (col as isize - (label_chars.len() / 2) as isize).clamp(0, max_start as isize) as usize;
    for (index, ch) in label_chars.into_iter().enumerate() {
        chars[start + index] = ch;
    }
    chars.into_iter().collect()
}

fn format_axis_time(time: DateTime<Utc>, elapsed: i64) -> String {
    let local = time.with_timezone(&Local);
    if elapsed >= 86_400 {
        local.format("%d/%m %H:%M").to_string()
    } else if elapsed < 60 {
        local.format("%H:%M:%S").to_string()
    } else {
        local.format("%H:%M").to_string()
    }
}

fn lttb_span(times: &[DateTime<Utc>]) -> String {
    let first = times[0];
    let last = times[times.len() - 1];
    let start = first.with_timezone(&Local);
    let end = last.with_timezone(&Local);
    let elapsed = (last - first).num_seconds().abs();
    let start_text = if elapsed >= 86_400 {
        start.format("%d/%m %H:%M").to_string()
    } else {
        start.format("%H:%M").to_string()
    };
    let end_text = if elapsed >= 86_400 {
        end.format("%d/%m %H:%M").to_string()
    } else if elapsed < 60 {
        end.format("%H:%M:%S").to_string()
    } else {
        end.format("%H:%M").to_string()
    };
    format!("{start_text} → {end_text}")
}

fn db_section(stats: &DbStats, width: usize, language: Language) -> Vec<String> {
    let group_label = if stats.group == GrowthGroup::Month {
        t(language, "growth_month", &[])
    } else {
        t(language, "growth_day", &[])
    };
    let growth = t(language, "db_growth", &[("group", &group_label)]);
    let separator = format!("{DIM}{}{RESET}", "─".repeat(width.min(48)));
    let mut out = vec![separator.clone()];
    let rows_unit = if stats.rows == 1 {
        t(language, "row", &[])
    } else {
        t(language, "rows", &[])
    };
    out.push(format!(
        "  {BOLD}DB{RESET} {}{} · {} {} · ~{}/{}",
        format_bytes(stats.size_bytes),
        growth,
        stats.rows,
        rows_unit,
        format_bytes(stats.avg_row_bytes),
        t(language, "row_unit", &[])
    ));
    if stats.periods.is_empty() {
        out.push(format!("  {DIM}{}{RESET}", t(language, "no_records", &[])));
    } else {
        let max_rows = stats
            .periods
            .iter()
            .map(|period| period.rows)
            .max()
            .unwrap_or(1)
            .max(1);
        for period in &stats.periods {
            let bar_width = 20usize;
            let filled =
                ((period.rows as f64 / max_rows as f64) * bar_width as f64).round() as usize;
            let bar = format!("{CYAN}{}{RESET}", "█".repeat(filled));
            out.push(format!(
                "  {DIM}{}{RESET} {}{} {} · {}",
                period.label,
                bar,
                " ".repeat(bar_width.saturating_sub(filled)),
                period.rows,
                format_bytes(period.bytes)
            ));
        }
    }
    out.push(separator);
    out
}

fn conversions(state: &State) -> String {
    let counterpart = if state.selected == "trm" {
        "te"
    } else {
        state.selected.as_str()
    };
    let source = state.snapshots.get(counterpart).and_then(|item| item.rate);
    let trm = state.snapshots.get("trm").and_then(|item| item.rate);
    let mut parts = vec![match (source, trm) {
        (Some(source), Some(trm)) => {
            let difference = trm - source;
            let color = if difference >= 0.0 { GREEN } else { RED };
            let label = source_short_label(counterpart);
            format!(
                "{BOLD}100 USD{RESET} {CYAN}{label} {} COP{RESET} {DIM}│{RESET} {YELLOW}TRM {} COP{RESET} {DIM}│{RESET} {color}diff {}{RESET}",
                format_cop(source * 100.0, 2),
                format_cop(trm * 100.0, 2),
                signed_number(difference * 100.0, 2)
            )
        }
        (Some(source), None) => {
            let label = source_short_label(counterpart);
            format!(
                "{BOLD}100 USD{RESET} {CYAN}{label} {} COP{RESET}",
                format_cop(source * 100.0, 2)
            )
        }
        (None, Some(trm)) => format!(
            "{BOLD}100 USD{RESET} {YELLOW}TRM {} COP{RESET}",
            format_cop(trm * 100.0, 2)
        ),
        _ => String::new(),
    }];
    if parts[0].is_empty() {
        parts[0] = format!("{DIM}{}{RESET}", t(state.language, "waiting_quotes", &[]));
    }
    format!("  {}", parts.remove(0))
}

fn footer(state: &State, keys: &[String]) -> String {
    if let Some(input) = &state.alert_input {
        let prompt = t(state.language, "alert_prompt", &[]);
        let mut line = format!("  {YELLOW}{prompt}{input}_{RESET}");
        if state.alert_invalid {
            let invalid = t(state.language, "alert_invalid", &[]);
            line.push_str(&format!(" {RED}{invalid}{RESET}"));
        }
        return line;
    }
    if let Some(notice) = &state.alert_notice {
        let source = source_label(&notice.source);
        let rate = format_cop(notice.rate, 2);
        let threshold = format_cop(notice.threshold, 2);
        let text = t(
            state.language,
            "alert_fired",
            &[
                ("source", &source),
                ("rate", &rate),
                ("threshold", &threshold),
            ],
        );
        return format!("  {RED}{BOLD}{text}{RESET}");
    }
    let status = display_status(state);
    let status_style = match state.status.as_str() {
        "ok" => GREEN_BG,
        "partial errors" => DIM_BG,
        "fetching..." => YELLOW,
        "starting" => GRAY,
        _ => DIM_BG,
    };
    let status_text = if status == "ok" {
        t(state.language, "status_ok", &[])
    } else if status == "partial errors" {
        t(state.language, "status_partial", &[])
    } else {
        status.clone()
    };
    let source_label = source_label(&state.selected);
    let source_line = format!(
        "{DIM}{}{RESET}",
        t(state.language, "source", &[("source", &source_label)])
    );
    let samples = state
        .history
        .get(&state.selected)
        .map(Vec::len)
        .unwrap_or(0);
    let samples_text = if samples == 1 {
        t(state.language, "chart_single", &[])
    } else {
        t(
            state.language,
            "chart_multi",
            &[("count", &samples.to_string()), ("min", "—"), ("max", "—")],
        )
    };
    let _ = keys;
    let suffix = samples_text.trim_start_matches(" · ");
    let mut line = format!(
        "  {status_style}{BOLD} {status_text} {RESET} {source_line} {DIM}· {suffix}{RESET}"
    );
    if let Some(threshold) = state.alert_threshold {
        let threshold_text = format_cop(threshold, 2);
        let alert = t(
            state.language,
            "alert_threshold",
            &[("threshold", &threshold_text)],
        );
        line.push_str(&format!(" {DIM}·{RESET} {YELLOW}{alert}{RESET}"));
    }
    line
}

fn display_status(state: &State) -> String {
    match state.status.as_str() {
        "starting" => t(state.language, "status_starting", &[]),
        "fetching..." => t(state.language, "status_fetching", &[]),
        "ok" => t(state.language, "status_ok", &[]),
        "partial errors" => t(state.language, "status_partial", &[]),
        "refresh requested" => t(state.language, "status_refresh", &[]),
        other => other.to_string(),
    }
}

fn visible_length(text: &str) -> usize {
    let mut visible = 0;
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
            visible += 1;
        }
    }
    visible
}

fn truncate(text: &str, width: usize) -> String {
    if width == 0 {
        return String::new();
    }
    if visible_length(text) <= width {
        return text.to_string();
    }
    let mut out = String::new();
    let mut visible = 0;
    let mut chars = text.chars().peekable();
    while let Some(ch) = chars.next() {
        if ch == '\x1b' {
            out.push(ch);
            if chars.peek() == Some(&'[') {
                out.push(chars.next().unwrap());
                for next in chars.by_ref() {
                    out.push(next);
                    if next.is_ascii_alphabetic() {
                        break;
                    }
                }
            }
        } else if visible < width {
            out.push(ch);
            visible += 1;
        } else {
            break;
        }
    }
    out.push_str(RESET);
    out
}

fn pad(text: &str, width: usize) -> String {
    let length = visible_length(text);
    if length >= width {
        text.to_string()
    } else {
        format!("{text}{}", " ".repeat(width - length))
    }
}
