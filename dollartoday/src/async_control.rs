use crate::error::DollarTodayError;
use std::env;
use std::fs::{self, OpenOptions};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::thread;
use std::time::Duration;

pub fn default_run_dir() -> PathBuf {
    if let Ok(dir) = env::var("DOLLARTODAY_RUN_DIR") {
        return PathBuf::from(dir);
    }
    home_dir().join(".local/share/dollartoday")
}

pub fn home_dir() -> PathBuf {
    env::var("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("."))
}

pub struct AsyncControl {
    run_dir: PathBuf,
}

impl AsyncControl {
    pub fn new(run_dir: impl Into<PathBuf>) -> Self {
        Self {
            run_dir: run_dir.into(),
        }
    }

    pub fn pid_path(&self) -> PathBuf {
        self.run_dir.join("dollartoday.pid")
    }

    pub fn log_path(&self) -> PathBuf {
        self.run_dir.join("dollartoday.log")
    }

    pub fn start(&self, interval: f64, db_path: &str) -> Result<u32, DollarTodayError> {
        fs::create_dir_all(&self.run_dir)
            .map_err(|err| DollarTodayError::Message(format!("Could not create run dir: {err}")))?;
        if let Some(pid) = self.running_pid() {
            return Err(DollarTodayError::Message(format!(
                "Async collector already running (PID {pid})"
            )));
        }
        let executable = env::current_exe().map_err(|err| {
            DollarTodayError::Message(format!("Could not locate executable: {err}"))
        })?;
        let log = OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.log_path())
            .map_err(|err| DollarTodayError::Message(format!("Could not open log: {err}")))?;
        let log_err = log
            .try_clone()
            .map_err(|err| DollarTodayError::Message(format!("Could not open log: {err}")))?;
        let child = Command::new(executable)
            .args([
                "--async-worker",
                "--interval",
                &interval.to_string(),
                "--db",
                db_path,
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::from(log))
            .stderr(Stdio::from(log_err))
            .spawn()
            .map_err(|err| DollarTodayError::Message(format!("Could not start worker: {err}")))?;
        let pid = child.id();
        fs::write(self.pid_path(), format!("{pid}\n"))
            .map_err(|err| DollarTodayError::Message(format!("Could not write PID file: {err}")))?;
        Ok(pid)
    }

    pub fn stop(&self) -> Result<Option<u32>, DollarTodayError> {
        let pid = match self.running_pid() {
            Some(pid) => pid,
            None => {
                let _ = fs::remove_file(self.pid_path());
                return Ok(None);
            }
        };
        unsafe {
            libc::kill(pid as i32, libc::SIGTERM);
        }
        for _ in 0..50 {
            if !process_alive(pid) {
                let _ = fs::remove_file(self.pid_path());
                return Ok(Some(pid));
            }
            thread::sleep(Duration::from_millis(100));
        }
        unsafe {
            libc::kill(pid as i32, libc::SIGKILL);
        }
        let _ = fs::remove_file(self.pid_path());
        Ok(Some(pid))
    }

    pub fn running_pid(&self) -> Option<u32> {
        let content = fs::read_to_string(self.pid_path()).ok()?;
        let pid: u32 = content.trim().parse().ok()?;
        if process_alive(pid) && is_dollartoday_worker(pid) {
            Some(pid)
        } else {
            None
        }
    }
}

fn process_alive(pid: u32) -> bool {
    unsafe { libc::kill(pid as i32, 0) == 0 }
}

fn is_dollartoday_worker(pid: u32) -> bool {
    let output = Command::new("ps")
        .args(["-p", &pid.to_string(), "-o", "command="])
        .output();
    match output {
        Ok(output) if output.status.success() => {
            let command = String::from_utf8_lossy(&output.stdout);
            command.contains("dollartoday") && command.contains("--async-worker")
        }
        _ => false,
    }
}
