use crate::rate_provider::RateResult;
use crate::rate_repository::GrowthGroup;
use crate::tui::messages::Message;
use crate::tui::state::{AlertNotice, State};
use crate::tui::time_range;
use std::collections::HashMap;

pub const HISTORY_LIMIT: usize = 20_000;

pub fn update(state: State, message: Message) -> State {
    match message {
        Message::FetchStarted => {
            let mut next = state;
            next.fetching = true;
            next.status = "fetching...".to_string();
            next
        }
        Message::Fetched(results) => apply_results(state, results),
        Message::Failed(error) => {
            let mut next = state;
            next.fetching = false;
            next.status = format!("error: {error}");
            next
        }
        Message::Key(key) => handle_key(state, key),
        Message::SelectSource(source) => {
            let mut next = state;
            next.selected = source;
            next.selected_index = None;
            next.zoom_level = 0;
            next
        }
        Message::SelectGrowthGroup(group) => {
            let mut next = state;
            next.growth_group = group;
            next
        }
        Message::MoveSelection(delta) => move_selection(state, delta),
        Message::Zoom(delta) => zoom(state, delta),
        Message::SelectRange(range) => {
            let mut next = state;
            next.range = range;
            next.selected_index = None;
            next
        }
        Message::DbStats(stats) => {
            let mut next = state;
            next.growth_group = stats.group.clone();
            next.db_stats = Some(stats);
            next
        }
        Message::Quit => {
            let mut next = state;
            next.quit = true;
            next
        }
    }
}

fn apply_results(state: State, results: Vec<RateResult>) -> State {
    let all_ok = results.iter().all(RateResult::ok);
    let mut snapshots = state.snapshots.clone();
    let mut history: HashMap<String, Vec<f64>> = state
        .history
        .iter()
        .map(|(key, values)| (key.clone(), values.clone()))
        .collect();
    let mut history_times: HashMap<String, Vec<chrono::DateTime<chrono::Utc>>> = state
        .history_times
        .iter()
        .map(|(key, values)| (key.clone(), values.clone()))
        .collect();
    let selected = state.selected.clone();
    let previous = history
        .get(&selected)
        .and_then(|values| values.last().copied())
        .or_else(|| {
            snapshots
                .get(&selected)
                .filter(|result| result.ok())
                .and_then(|result| result.rate)
        });
    let selected_rate = results
        .iter()
        .find(|result| result.source == selected && result.ok())
        .and_then(|result| result.rate);

    for result in results {
        snapshots.insert(result.source.clone(), result.clone());
        if result.error.is_some() {
            continue;
        }
        if let Some(rate) = result.rate {
            let series = history.entry(result.source.clone()).or_default();
            series.push(rate);
            if series.len() > HISTORY_LIMIT {
                let excess = series.len() - HISTORY_LIMIT;
                series.drain(0..excess);
            }
        }
        let times = history_times.entry(result.source.clone()).or_default();
        times.push(result.fetched_at);
        if times.len() > HISTORY_LIMIT {
            let excess = times.len() - HISTORY_LIMIT;
            times.drain(0..excess);
        }
    }

    let mut armed = state.alert_armed;
    let mut notice = None;
    match (state.alert_threshold, selected_rate) {
        (None, _) => armed = true,
        (Some(threshold), Some(rate)) => {
            if armed && previous.is_some_and(|value| value < threshold) && rate >= threshold {
                armed = false;
                notice = Some(AlertNotice {
                    source: selected,
                    rate,
                    threshold,
                });
            } else if !armed && rate < threshold {
                armed = true;
            }
        }
        _ => {}
    }

    let mut next = state;
    next.snapshots = snapshots;
    next.history = history;
    next.history_times = history_times;
    next.fetching = false;
    next.status = if all_ok {
        "ok".to_string()
    } else {
        "partial errors".to_string()
    };
    next.alert_armed = armed;
    next.alert_notice = notice;
    next
}

fn handle_key(state: State, key: char) -> State {
    if key == '\u{3}' {
        return update(state, Message::Quit);
    }
    if state.alert_input.is_some() {
        return handle_alert_key(state, key);
    }

    match key {
        'q' | 'Q' | '\u{1b}' => update(state, Message::Quit),
        's' | 'S' => cycle_source(state),
        '1' | '2' | '3' => {
            let index = (key as u8 - b'1') as usize;
            if let Some(source) = state.sources.get(index).cloned() {
                update(state, Message::SelectSource(source))
            } else {
                state
            }
        }
        'g' | 'G' => {
            let next_group = if state.growth_group == GrowthGroup::Month {
                GrowthGroup::Day
            } else {
                GrowthGroup::Month
            };
            update(state, Message::SelectGrowthGroup(next_group))
        }
        'f' | 'F' => {
            let next = state.range.next();
            update(state, Message::SelectRange(next))
        }
        'a' | 'A' => {
            let mut next = state;
            next.alert_input = Some(String::new());
            next.alert_invalid = false;
            next
        }
        'r' | 'R' => {
            let mut next = state;
            next.status = "refresh requested".to_string();
            next
        }
        'h' | 'H' => update(state, Message::MoveSelection(-1)),
        'l' | 'L' => update(state, Message::MoveSelection(1)),
        '+' | '=' | 'k' | 'K' => update(state, Message::Zoom(1)),
        '-' | '_' | 'j' | 'J' => update(state, Message::Zoom(-1)),
        _ => state,
    }
}

fn handle_alert_key(mut state: State, key: char) -> State {
    match key {
        '\r' | '\n' => {
            let input = state.alert_input.clone().unwrap_or_default();
            match parse_alert_threshold(&input) {
                Some(threshold) => {
                    state.alert_threshold = threshold;
                    state.alert_armed = true;
                    state.alert_input = None;
                    state.alert_invalid = false;
                    state.alert_notice = None;
                }
                None => state.alert_invalid = true,
            }
        }
        '\u{1b}' => {
            state.alert_input = None;
            state.alert_invalid = false;
        }
        '\u{7f}' | '\u{8}' => {
            if let Some(input) = state.alert_input.as_mut() {
                input.pop();
            }
            state.alert_invalid = false;
        }
        ch if ch.is_ascii_digit() || ch == '.' || ch == ',' => {
            if let Some(input) = state.alert_input.as_mut() {
                input.push(ch);
            }
            state.alert_invalid = false;
        }
        _ => {}
    }
    state
}

fn parse_alert_threshold(input: &str) -> Option<Option<f64>> {
    let text = input.trim().replace(',', ".");
    if text.is_empty() {
        return Some(None);
    }
    match text.parse::<f64>() {
        Ok(value) if value.is_finite() && value > 0.0 => Some(Some(value)),
        _ => None,
    }
}

fn move_selection(state: State, delta: i32) -> State {
    let length = state
        .history
        .get(&state.selected)
        .map(Vec::len)
        .unwrap_or(0);
    if length == 0 {
        return state;
    }
    let lower = visible_start(&state, length);
    let current = state
        .selected_index
        .unwrap_or(length - 1)
        .clamp(lower, length - 1) as i32;
    let next_index = (current + delta).clamp(lower as i32, length as i32 - 1) as usize;
    let mut next = state;
    next.selected_index = Some(next_index);
    next
}

fn visible_start(state: &State, length: usize) -> usize {
    let aligned = state
        .history_times
        .get(&state.selected)
        .filter(|times| times.len() == length);
    match aligned {
        Some(times) => time_range::start_index(state.range, times).min(length - 1),
        None => 0,
    }
}

fn zoom(state: State, delta: i32) -> State {
    let level = (state.zoom_level as i32 + delta).clamp(0, 14) as usize;
    let mut next = state;
    next.zoom_level = level;
    next
}

fn cycle_source(state: State) -> State {
    let keys = &state.sources;
    if keys.is_empty() {
        return state;
    }
    let next_index = keys
        .iter()
        .position(|key| key == &state.selected)
        .map(|index| (index + 1) % keys.len())
        .unwrap_or(0);
    let next_source = keys[next_index].clone();
    update(state, Message::SelectSource(next_source))
}
