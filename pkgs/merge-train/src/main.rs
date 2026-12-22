//! `merge-train [--dry-run]`: same flags, environment and exit codes as
//! `merge-train.sh`.

use std::path::PathBuf;
use std::process::ExitCode;

use merge_train::config::Config;
use merge_train::sys::{preflight, Start, SysHost};
use merge_train::train;

fn usage() -> ExitCode {
    eprintln!("usage: merge-train [--dry-run]");
    ExitCode::from(2)
}

fn script_dir(cfg: &Config) -> PathBuf {
    if let Some(dir) = &cfg.script_dir {
        // The train changes to its worktree before it calls the scripts.
        return std::path::absolute(dir).unwrap_or_else(|_| PathBuf::from(dir));
    }
    // Next to the binary when installed together with the scripts, else
    // the directory the binary was started from.
    std::env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(PathBuf::from))
        .unwrap_or_else(|| PathBuf::from("."))
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let dry_run = match args.as_slice() {
        [] => false,
        [flag] if flag == "--dry-run" => true,
        _ => return usage(),
    };

    let cfg = match Config::from_env() {
        Ok(cfg) => cfg,
        Err(err) => {
            eprintln!("error: {err}");
            return ExitCode::FAILURE;
        }
    };

    let mut host = SysHost::new(cfg.clone(), script_dir(&cfg));
    let started = match preflight(&mut host) {
        Ok(Start::Ready(started)) => started,
        Ok(Start::LockHeld) => {
            println!("another run holds the lock; exiting");
            return ExitCode::SUCCESS;
        }
        Err(msg) => {
            eprintln!("error: {msg}");
            return ExitCode::FAILURE;
        }
    };

    match train::run(&cfg, started.require_signed, &mut host, dry_run) {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("error: {err}");
            ExitCode::FAILURE
        }
    }
}
