# AGENTS.md

## Repo layout

- `dolar-hoy.rb` is the only dolarhoy entrypoint: thin loader for `lib/dolar_hoy.rb` + `CLI.new.run(ARGV)`. No bundler/package manifest; gems are installed globally (`nokogiri`, `sqlite3`; `sqlite3` is required lazily in `RateRepository#initialize`).
- `lib/dolar_hoy/` domain modules (`RateScraper`, scrapers, `SourceRegistry`, `RateProvider`/`PersistingProvider`, `Formatter`, `RateRepository`, `CLI`).
- `lib/dolar_hoy/tui/` is an Elm-style loop: `Messages` -> `Update.update(state, msg)` -> `View.render(state)`; `App` owns the polling thread/queue and raw-mode `Screen`.
- `lib/dolar_hoy/ops/` is isolated ops tooling (e.g. `Health` process resource report); keep it separate from core rate/business logic.
- Root shell scripts (`sync-obsidian.sh`, `for-bash.sh`) and keyboard files are unrelated to dolarhoy.

## Commands and tests

- All tests: `ruby test/all.rb` (Minitest; currently 131 tests).
- Single file: `ruby test/tui_test.rb`; single test: `ruby test/tui_test.rb -n /pattern/`.
- Always run tests after TUI/CLI changes. Tests must not create `~/.local/share/dolarhoy`: `run_cli` in `test/dolar_hoy_test.rb` prepends `--no-store` unless `--db/--store/--no-store` is present. For manual CLI/async runs use `--no-store` or a temp `--db /tmp/...` (`DOLARHOY_DB`) and `DOLARHOY_RUN_DIR` for pid/log files.

## Behavioral quirks

- No args launches the TUI. Passing any legacy action flag (`--once`, `--source`, `--compare`, `--cop`, `--usd`, `--rate`) switches to single-shot CLI mode. `--hours`/`--days` are TUI-only history filters (mutually exclusive, positive); they filter seeded history and set the chart title filter label but do not filter CLI output.
- Async collector: `--async-start` spawns detached `dolar-hoy.rb --async-worker --interval N --db PATH` (hidden flag) polling all sources every 5m (300s), persisting via `PersistingProvider`; `--async-stop` sends TERM via pid file. `--info` prints PID/uptime/RSS/CPU via `ps` and warns if not running, missing, RSS > 150 MB, or CPU > 50%. PID/log default to `~/.local/share/dolarhoy/dolarhoy.{pid,log}` (`DOLARHOY_RUN_DIR` overrides); start rejects `--no-store`; worker logs per-source fetch errors to its log and keeps looping.
- Storage defaults ON (`~/.local/share/dolarhoy/rates.sqlite3`); `--no-store` disables it; precedence for path is `--db` > `DOLARHOY_DB` > default. Writes use `INSERT OR IGNORE` on `UNIQUE(source, fetched_at)` with UTC ISO8601(3) timestamps. `stats` groups growth by `substr(fetched_at, 1, 10|7)` and `size_bytes` includes `-wal`/`-shm`.
- `--compare trm` requires `--rate`; `--rate` requires `--compare`. `--compare` always uses TRM/manual as reference and the listed source as comparison.
- TUI keys: `q` quit, `r` refresh, `s` switch chart source, `1`/`2` select source, `g` toggle growth day/month (reloads stats). TUI redraws on state changes and SIGWINCH terminal resize (tmux pane resize); `Screen#draw` converts `\n` to `\r\n` because raw mode disables ONLCR.
- UI defaults to English; `--spanish` switches TUI/CLI labels via `lib/dolar_hoy/i18n.rb` (State has `language`, default `:en`). Keep `en`/`es` string keys in sync. View tests assert exact terminal dimensions (e.g. 80x24, narrow 40x15) and exact chart titles/heights; keep padding/truncation and `chart_height = [@height - fixed_size, 2].max` intact when editing `view.rb`. History chart includes y-axis min/mid/max labels and an x-axis time span from `history_times` (seeded via `RateRepository#history_series`); keep `history`/`history_times` aligned.
