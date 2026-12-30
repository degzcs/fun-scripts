use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Debug, Clone, PartialEq)]
pub struct HealthReport {
    pub pid: Option<u32>,
    pub running: bool,
    pub uptime: Option<String>,
    pub rss_kb: Option<u64>,
    pub cpu_percent: Option<f64>,
    pub command: Option<String>,
    pub warnings: Vec<String>,
}

pub struct Health {
    pid_path: PathBuf,
}

impl Health {
    pub fn new(run_dir: impl AsRef<Path>) -> Self {
        Self {
            pid_path: run_dir.as_ref().join("dollartoday.pid"),
        }
    }

    pub fn report(&self) -> HealthReport {
        let pid = read_pid(&self.pid_path);
        let Some(pid) = pid else {
            return HealthReport {
                pid: None,
                running: false,
                uptime: None,
                rss_kb: None,
                cpu_percent: None,
                command: None,
                warnings: vec!["Collector is not running (no PID file)".to_string()],
            };
        };
        let process = ps_process(pid);
        let running = process.is_some();
        let mut warnings = Vec::new();
        if !running {
            warnings.push(format!("Collector process {pid} is not running"));
        }
        let (uptime, rss_kb, cpu_percent, command) = match process {
            Some(process) => (
                Some(process.uptime),
                Some(process.rss_kb),
                Some(process.cpu_percent),
                Some(process.command),
            ),
            None => (None, None, None, None),
        };
        if let Some(rss) = rss_kb {
            if rss > 150 * 1024 {
                warnings.push(format!(
                    "High memory usage: {} MB (threshold 150 MB)",
                    rss / 1024
                ));
            }
        }
        if let Some(cpu) = cpu_percent {
            if cpu > 50.0 {
                warnings.push(format!("High CPU usage: {cpu:.1}% (threshold 50%)"));
            }
        }
        HealthReport {
            pid: Some(pid),
            running,
            uptime,
            rss_kb,
            cpu_percent,
            command,
            warnings,
        }
    }

    pub fn print(&self) {
        let report = self.report();
        let mut lines = Vec::new();
        match report.pid {
            Some(pid) => lines.push(format!("PID: {pid}")),
            None => lines.push("PID: —".to_string()),
        }
        if report.running {
            lines.push(format!(
                "Status: running · uptime {} · RSS {} MB · CPU {:.1}%",
                report.uptime.as_deref().unwrap_or("?"),
                report.rss_kb.unwrap_or(0) / 1024,
                report.cpu_percent.unwrap_or(0.0)
            ));
            if let Some(command) = &report.command {
                lines.push(format!("Command: {command}"));
            }
        } else {
            lines.push("Status: not running".to_string());
        }
        for warning in &report.warnings {
            lines.push(format!("⚠️  {warning}"));
        }
        println!("{}", lines.join("\n"));
    }
}

pub struct PsProcess {
    pub uptime: String,
    pub rss_kb: u64,
    pub cpu_percent: f64,
    pub command: String,
}

fn read_pid(path: &Path) -> Option<u32> {
    let content = fs::read_to_string(path).ok()?;
    content.trim().parse().ok()
}

fn ps_process(pid: u32) -> Option<PsProcess> {
    let output = Command::new("ps")
        .args(["-p", &pid.to_string(), "-o", "etime=,rss=,pcpu=,command="])
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    parse_ps(&String::from_utf8_lossy(&output.stdout))
}

pub fn parse_ps(output: &str) -> Option<PsProcess> {
    let line = output.trim().lines().next()?.trim();
    let mut parts = line.split_whitespace();
    let uptime = parts.next()?.to_string();
    let rss_kb: u64 = parts.next()?.parse().ok()?;
    let cpu_percent: f64 = parts.next()?.parse().ok()?;
    let command = parts.collect::<Vec<_>>().join(" ");
    Some(PsProcess {
        uptime,
        rss_kb,
        cpu_percent,
        command,
    })
}
