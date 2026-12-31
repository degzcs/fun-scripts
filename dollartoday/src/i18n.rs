#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Language {
    #[default]
    En,
    Es,
}

pub fn template(language: Language, key: &str) -> &'static str {
    match (language, key) {
        (Language::En, "header_controls") => {
            "every %{interval} · ←→ point · ↑↓ zoom · f range · a alert · q quit · r refresh · s source · g day/month"
        }
        (Language::Es, "header_controls") => {
            "cada %{interval} · ←→ punto · ↑↓ zoom · f rango · a alerta · q salir · r refrescar · s fuente · g día/mes"
        }
        (Language::En, "waiting_data") => "waiting for data...",
        (Language::Es, "waiting_data") => "esperando datos...",
        (Language::En, "updated_at") => "updated %{time}",
        (Language::Es, "updated_at") => "actualizado %{time}",
        (Language::En, "updating") => "updating...",
        (Language::Es, "updating") => "actualizando...",
        (Language::En, "history_chart") => "History · %{label}",
        (Language::En, "range_label") => "f range",
        (Language::Es, "range_label") => "f rango",
        (Language::En, "alert_prompt") => "alert threshold COP (empty disables): ",
        (Language::Es, "alert_prompt") => "umbral de alerta COP (vacío desactiva): ",
        (Language::En, "alert_invalid") => "invalid threshold",
        (Language::Es, "alert_invalid") => "umbral inválido",
        (Language::En, "alert_fired") => "ALERT: %{source} %{rate} COP ≥ %{threshold} COP",
        (Language::Es, "alert_fired") => "ALERTA: %{source} %{rate} COP ≥ %{threshold} COP",
        (Language::En, "alert_threshold") => "alert ≥ %{threshold} COP",
        (Language::Es, "alert_threshold") => "alerta ≥ %{threshold} COP",
        (Language::En, "alert_notification_title") => "USD/COP alert",
        (Language::Es, "alert_notification_title") => "Alerta USD/COP",
        (Language::En, "alert_notification_body") => "%{source} is %{rate} COP (≥ %{threshold} COP)",
        (Language::Es, "alert_notification_body") => "%{source} está en %{rate} COP (≥ %{threshold} COP)",
        (Language::Es, "history_chart") => "Historial · %{label}",
        (Language::En, "collecting") => "(collecting data...)",
        (Language::Es, "collecting") => "(recolectando datos...)",
        (Language::En, "chart_empty") => " · %{label} · 0 samples",
        (Language::Es, "chart_empty") => " · %{label} · 0 muestras",
        (Language::En, "chart_single") => " · 1 sample",
        (Language::Es, "chart_single") => " · 1 muestra",
        (Language::En, "chart_multi") => " · %{count} samples · min %{min} · max %{max}",
        (Language::En, "chart_count") => " · %{count} samples",
        (Language::Es, "chart_multi") => " · %{count} muestras · mín %{min} · máx %{max}",
        (Language::Es, "chart_count") => " · %{count} muestras",
        (Language::En, "chart_filter") => "%{base} · filter: %{filter}",
        (Language::En, "selected_point") => "selected %{time} · %{rate} COP · %{index}/%{total}",
        (Language::En, "zoom_level") => "zoom ×%{factor}",
        (Language::Es, "chart_filter") => "%{base} · filtro: %{filter}",
        (Language::Es, "selected_point") => {
            "seleccionado %{time} · %{rate} COP · %{index}/%{total}"
        }
        (Language::Es, "zoom_level") => "zoom ×%{factor}",
        (Language::En, "db_no_storage") => "DB: storage disabled",
        (Language::Es, "db_no_storage") => "DB: sin almacenamiento",
        (Language::En, "db_growth") => " · growth by %{group} (g)",
        (Language::Es, "db_growth") => " · crecimiento por %{group} (g)",
        (Language::En, "growth_day") => "day",
        (Language::Es, "growth_day") => "día",
        (Language::En, "growth_month") => "month",
        (Language::Es, "growth_month") => "mes",
        (Language::En, "no_records") => "No records yet",
        (Language::Es, "no_records") => "Sin registros aún",
        (Language::En, "row") => "row",
        (Language::Es, "row") => "fila",
        (Language::En, "rows") => "rows",
        (Language::Es, "rows") => "filas",
        (Language::En, "row_unit") => "row",
        (Language::Es, "row_unit") => "fila",
        (Language::En, "waiting_quotes") => "waiting for rates...",
        (Language::Es, "waiting_quotes") => "esperando cotizaciones...",
        (Language::En, "difference_none") => "TRM vs %{source} difference: —",
        (Language::Es, "difference_none") => "Diferencia TRM vs %{source}: —",
        (Language::En, "difference") => "TRM vs %{source} difference: %{amount}",
        (Language::Es, "difference") => "Diferencia TRM vs %{source}: %{amount}",
        (Language::En, "source") => "source: %{source}",
        (Language::Es, "source") => "fuente: %{source}",
        (Language::En, "status_starting") => "starting",
        (Language::Es, "status_starting") => "iniciando",
        (Language::En, "status_fetching") => "fetching...",
        (Language::Es, "status_fetching") => "actualizando...",
        (Language::En, "status_ok") => "ok",
        (Language::Es, "status_ok") => "ok",
        (Language::En, "status_partial") => "partial errors",
        (Language::Es, "status_partial") => "errores parciales",
        (Language::En, "status_refresh") => "refresh requested",
        (Language::Es, "status_refresh") => "actualización solicitada",
        (Language::En, "compare_manual") => "Reference (manual)",
        (Language::Es, "compare_manual") => "Referencia (manual)",
        (Language::En, "compare_official") => "TRM (official)",
        (Language::Es, "compare_official") => "TRM (oficial)",
        (Language::En, "compare_diff_line") => "Difference: %{amount} COP (%{pct}%)",
        (Language::Es, "compare_diff_line") => "Diferencia: %{amount} COP (%{pct}%)",
        (Language::En, "compare_usd_line") => "%{amount} USD with %{label} ≈ %{cop} COP",
        (Language::Es, "compare_usd_line") => "%{amount} USD con %{label} ≈ %{cop} COP",
        (Language::En, "compare_cop_line") => "%{amount} COP with %{label} ≈ %{usd} USD",
        (Language::Es, "compare_cop_line") => "%{amount} COP con %{label} ≈ %{usd} USD",
        (Language::En, "compare_usd_diff") => "Difference: %{amount} COP",
        (Language::Es, "compare_usd_diff") => "Diferencia: %{amount} COP",
        (Language::En, "compare_cop_diff") => "Difference: %{amount} USD",
        (Language::Es, "compare_cop_diff") => "Diferencia: %{amount} USD",
        (Language::En, "filter_last_hours") => "last %{n} h",
        (Language::Es, "filter_last_hours") => "últimas %{n} h",
        (Language::En, "filter_last_days") => "last %{n} d",
        (Language::Es, "filter_last_days") => "últimos %{n} d",
        (Language::En, "filter_recent") => "recent",
        (Language::Es, "filter_recent") => "recientes",
        (Language::En, "err_rate_requires_compare") => "❌ --rate requires --compare",
        (Language::Es, "err_rate_requires_compare") => "❌ --rate requires --compare",
        (Language::En, "err_compare_trm_requires_rate") => "❌ --compare trm requires --rate",
        (Language::Es, "err_compare_trm_requires_rate") => "❌ --compare trm requires --rate",
        (Language::En, "err_interval_positive") => "❌ --interval must be positive",
        (Language::Es, "err_interval_positive") => "❌ --interval must be positive",
        (Language::En, "err_hours_or_days") => "❌ use either --hours or --days",
        (Language::Es, "err_hours_or_days") => "❌ use either --hours or --days",
        (Language::En, "err_hours_positive") => "❌ --hours must be positive",
        (Language::Es, "err_hours_positive") => "❌ --hours must be positive",
        (Language::En, "err_days_positive") => "❌ --days must be positive",
        (Language::Es, "err_days_positive") => "❌ --days must be positive",
        (Language::En, "err_async_start_stop") => "❌ use either --async-start or --async-stop",
        (Language::Es, "err_async_start_stop") => "❌ use either --async-start or --async-stop",
        (Language::En, "err_async_requires_storage") => "❌ --async-start requires storage",
        (Language::Es, "err_async_requires_storage") => "❌ --async-start requires storage",
        (Language::En, "err_info_async_conflict") => {
            "❌ --info cannot be combined with async start/stop"
        }
        (Language::Es, "err_info_async_conflict") => {
            "❌ --info cannot be combined with async start/stop"
        }
        _ => "",
    }
}

pub fn t(language: Language, key: &str, vars: &[(&str, &str)]) -> String {
    let mut out = template(language, key).to_string();
    for (name, value) in vars {
        out = out.replace(&format!("%{{{name}}}"), value);
    }
    out
}
