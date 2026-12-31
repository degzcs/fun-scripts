use crate::rate_provider::RateResult;
use crate::rate_repository::GrowthGroup;
use crate::tui::messages::Message;
use crate::tui::state::State;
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
    next
}

fn handle_key(state: State, key: char) -> State {
    match key {
        'q' | 'Q' | '\u{3}' => update(state, Message::Quit),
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
