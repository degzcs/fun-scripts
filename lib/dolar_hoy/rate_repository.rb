require 'time'
require 'fileutils'

module DolarHoy
  class RateRepository
    RETENTION_SECONDS = 100 * 86_400

    def initialize(path)
      require 'sqlite3'
      @path = path
      @mutex = Mutex.new
      prepare_directory(path)
      @db = SQLite3::Database.new(path)
      @db.busy_timeout = 5000
      @db.execute('PRAGMA journal_mode = WAL')
      migrate
      prune_expired
    end

    def save_results(results)
      results.each do |result|
        save_rate(result.source, result.rate, result.fetched_at) if result.ok? && result.rate
      end
      prune_expired
      results
    end

    def save_rate(source, rate, fetched_at = Time.now)
      @mutex.synchronize do
        @db.execute(
          'INSERT OR IGNORE INTO rates (source, rate, fetched_at) VALUES (?, ?, ?)',
          [source.to_s, rate, fetched_at.utc.iso8601(3)]
        )
      end
      true
    end

    def history(source, limit: nil, since: nil)
      history_series(source, limit: limit, since: since).map(&:first)
    end

    def history_series(source, limit: nil, since: nil)
      sql = +'SELECT rate, fetched_at FROM rates WHERE source = ?'
      params = [source.to_s]
      if since
        sql << ' AND fetched_at >= ?'
        params << since.utc.iso8601(3)
      end
      sql << ' ORDER BY fetched_at DESC'
      if limit
        sql << ' LIMIT ?'
        params << limit
      end

      rows = @mutex.synchronize { @db.execute(sql, params) }
      rows.map { |rate, fetched_at| [rate, Time.iso8601(fetched_at)] }.reverse
    end

    def size_bytes
      return 0 if @path == ':memory:'

      [@path, "#{@path}-wal", "#{@path}-shm"].sum do |file|
        File.exist?(file) ? File.size(file) : 0
      end
    end

    def stats(group: :day, periods: 7)
      size = size_bytes
      total = count
      avg_row_bytes = total.zero? ? 0 : (size.to_f / total).round
      key_length = group == :month ? 7 : 10
      rows = @mutex.synchronize do
        @db.execute(
          'SELECT substr(fetched_at, 1, ?) AS period, COUNT(*) AS total ' \
          'FROM rates GROUP BY period ORDER BY period DESC LIMIT ?',
          [key_length, periods]
        )
      end

      period_data = rows.reverse.map do |period, period_rows|
        { label: period, rows: period_rows, bytes: (period_rows * avg_row_bytes).round }
      end

      {
        size_bytes: size,
        rows: total,
        avg_row_bytes: avg_row_bytes,
        group: group,
        periods: period_data
      }
    end

    def latest(source)
      row = @mutex.synchronize do
        @db.get_first_row(
          'SELECT rate, fetched_at FROM rates WHERE source = ? ORDER BY fetched_at DESC LIMIT 1',
          [source.to_s]
        )
      end
      return nil unless row

      RateResult.new(source: source.to_sym, rate: row[0], fetched_at: Time.iso8601(row[1]), error: nil)
    end

    def count(source = nil)
      @mutex.synchronize do
        if source
          @db.get_first_value('SELECT COUNT(*) FROM rates WHERE source = ?', [source.to_s])
        else
          @db.get_first_value('SELECT COUNT(*) FROM rates')
        end
      end
    end

    def close
      @mutex.synchronize do
        @db.close unless @db.closed?
      end
    end

    def prune_expired(now = Time.now.utc)
      cutoff = (now - RETENTION_SECONDS).utc.iso8601(3)
      @mutex.synchronize do
        @db.execute('DELETE FROM rates WHERE fetched_at < ?', [cutoff])
      end
    end

    private

    def prepare_directory(path)
      return if path == ':memory:'

      directory = File.dirname(path)
      FileUtils.mkdir_p(directory) unless directory == '.'
    end

    def migrate
      @mutex.synchronize do
        @db.execute_batch(<<~SQL)
          CREATE TABLE IF NOT EXISTS rates (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            source TEXT NOT NULL,
            rate REAL NOT NULL,
            fetched_at TEXT NOT NULL,
            UNIQUE(source, fetched_at)
          );
          CREATE INDEX IF NOT EXISTS idx_rates_source_fetched_at ON rates(source, fetched_at);
          CREATE INDEX IF NOT EXISTS idx_rates_fetched_at ON rates(fetched_at);
        SQL
      end
    end
  end
end
