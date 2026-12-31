# Usage:
#   dolarhoy                                     # live terminal dashboard (charts + numbers)
#   dolarhoy --tui --interval 2                  # dashboard polling every 2s
#   dolarhoy --once                              # print current rate once (TradingEconomics)
#   dolarhoy --usd 1                             # 1 USD to COP
#   dolarhoy --cop 1000000                       # 1.000.000 COP to USD
#   dolarhoy --usd 1 --source trm                # use official TRM source
#   dolarhoy --compare te                        # compare official TRM vs TradingEconomics
#   dolarhoy --compare te --usd 1                # compare + conversions
#   dolarhoy --compare te --rate 3500            # compare vs a manual reference rate
#   dolarhoy --compare trm --usd 8100 --rate 3500 # compare manual rate vs official TRM
# Sources: te (TradingEconomics, default), trm (official Superfinanciera TRM), google (Google Finance)
# Storage (requires sqlite3 gem; enabled by default at ~/.local/share/dolarhoy/rates.sqlite3):
#   dolarhoy --no-store                          # disable SQLite storage/loading
#   dolarhoy --db rates.sqlite3 --once           # use a custom SQLite DB
#   DOLARHOY_DB=rates.sqlite3 dolarhoy           # custom DB path via env var
#   dolarhoy --hours 6                           # TUI: load history from last 6 hours
#   dolarhoy --spanish                           # use Spanish UI (default: English)
#   dolarhoy --days 7                            # TUI: load history from last 7 days
# TUI keys: q quit, r refresh, s switch chart source, 1/2/3 select source, g growth day/month
# Background collector (stores rates every 60s by default; override with --interval):
#   dolarhoy --async-start                       # start background collector
#   dolarhoy --async-stop                        # stop background collector
#   dolarhoy --info                              # show async worker resource stats and warnings

require_relative 'lib/dolar_hoy'

DolarHoy::CLI.new.run(ARGV) if __FILE__ == $PROGRAM_NAME
