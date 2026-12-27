//! The real [`Host`]: `git` and `gh` as subprocesses, the gate and commit
//! checks as the existing helper scripts. Replacing the `gh` calls with a
//! native client later only touches this file.

use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::Deserialize;

use crate::candidates::PullRequest;
use crate::checks::CheckRun;
use crate::config::{Config, REQUIRED_OWNER};
use crate::eligibility::Gate;
use crate::host::{Host, HostError, HostResult, TrialMerge};

pub const HELPERS: [&str; 3] = [
    "merge-train-gate.sh",
    "check-no-fixups.sh",
    "verify-signed.sh",
];

pub struct SysHost {
    cfg: Config,
    script_dir: PathBuf,
    started: Instant,
}

fn fail(what: &str, out: &Output) -> HostError {
    let err = String::from_utf8_lossy(&out.stderr);
    HostError(format!(
        "{what} failed ({}): {}",
        out.status,
        err.trim_end()
    ))
}

fn text(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).trim_end().to_owned()
}

/// The clashing files in the output of `git merge-tree --write-tree
/// --name-only`: the first line is the result tree, the file names follow,
/// up to a blank line.
fn clashing_files(output: &str) -> Vec<String> {
    output
        .lines()
        .skip(1)
        .take_while(|line| !line.is_empty())
        .map(str::to_owned)
        .collect()
}

/// GitHub's transient server errors, the ones worth retrying.
fn is_transient(stderr: &str) -> bool {
    if ["Gateway Timeout", "Bad Gateway", "Service Unavailable"]
        .iter()
        .any(|needle| stderr.contains(needle))
    {
        return true;
    }
    ["HTTP 5", "status code: 5"].iter().any(|prefix| {
        stderr.match_indices(prefix).any(|(at, _)| {
            stderr
                .get(at.saturating_add(prefix.len())..)
                .is_some_and(|rest| {
                    rest.chars().take(2).all(|c| c.is_ascii_digit()) && rest.len() >= 2
                })
        })
    })
}

/// `2026-12-05T01:14:03Z` from seconds since the epoch.
// Every term is bounded by the modular steps before it, so none can overflow.
#[allow(clippy::arithmetic_side_effects)]
pub fn iso8601_utc(epoch_secs: u64) -> String {
    let days = epoch_secs / 86_400;
    let rem = epoch_secs % 86_400;
    // Civil date from a day count (Howard Hinnant's algorithm).
    let z = i64::try_from(days).unwrap_or(0).saturating_add(719_468);
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let year = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = if month <= 2 { year + 1 } else { year };
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}Z",
        rem / 3_600,
        rem % 3_600 / 60,
        rem % 60
    )
}

impl SysHost {
    pub fn new(cfg: Config, script_dir: PathBuf) -> Self {
        Self {
            cfg,
            script_dir,
            started: Instant::now(),
        }
    }

    fn run(&self, program: &str, args: &[&str]) -> HostResult<Output> {
        Command::new(program)
            .args(args)
            .stdin(Stdio::null())
            .output()
            .map_err(|e| HostError(format!("could not run {program}: {e}")))
    }

    /// stdout of a git command, or the error with git's stderr.
    fn git(&self, args: &[&str]) -> HostResult<String> {
        let out = self.run("git", args)?;
        if out.status.success() {
            Ok(text(&out.stdout))
        } else {
            Err(fail(&format!("git {}", args.join(" ")), &out))
        }
    }

    /// `gh`, retrying GitHub's transient 5xx answers with a growing delay.
    pub fn gh(&mut self, args: &[&str]) -> HostResult<String> {
        let mut attempt: u32 = 1;
        loop {
            let out = self.run("gh", args)?;
            let stderr = String::from_utf8_lossy(&out.stderr).into_owned();
            if out.status.success() {
                if !stderr.is_empty() {
                    eprint!("{stderr}");
                }
                return Ok(text(&out.stdout));
            }
            if attempt > self.cfg.gh_retries || !is_transient(&stderr) {
                return Err(fail(&format!("gh {}", args.join(" ")), &out));
            }
            let delay = self.cfg.gh_retry_delay.saturating_mul(u64::from(attempt));
            let head: String = stderr
                .chars()
                .take(200)
                .collect::<String>()
                .replace('\n', " ");
            eprintln!(
                "{} merge-train: gh {} {}: transient GitHub error (attempt {attempt}/{}); retrying in {delay}s: {head}",
                iso8601_utc(unix_now()),
                args.first().copied().unwrap_or(""),
                args.get(1).copied().unwrap_or(""),
                self.cfg.gh_retries
            );
            std::thread::sleep(Duration::from_secs(delay));
            attempt = attempt.saturating_add(1);
        }
    }

    fn helper(&self, name: &str) -> PathBuf {
        self.script_dir.join(name)
    }

    fn range(&self, head: &str) -> String {
        format!("{}/{}..{head}", self.cfg.remote, self.cfg.base)
    }

    fn json<T: for<'de> Deserialize<'de>>(&mut self, args: &[&str]) -> HostResult<T> {
        let out = self.gh(args)?;
        serde_json::from_str(&out)
            .map_err(|e| HostError(format!("gh {}: unreadable answer: {e}", args.join(" "))))
    }
}

fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

#[derive(Deserialize)]
struct Number {
    number: u64,
}

#[derive(Deserialize)]
struct Url {
    url: String,
}

#[derive(Deserialize)]
struct Comments {
    comments: Vec<Body>,
}

#[derive(Deserialize)]
struct Body {
    body: String,
}

#[derive(Deserialize)]
struct CheckRuns {
    check_runs: Vec<CheckRun>,
}

#[derive(Deserialize)]
struct RunRow {
    #[serde(rename = "databaseId")]
    database_id: u64,
    conclusion: Option<String>,
}

impl Host for SysHost {
    fn log(&mut self, message: &str) {
        let mut out = std::io::stdout().lock();
        // A closed stdout must not stop a train that is mid-land.
        let _ = writeln!(out, "{} merge-train: {message}", iso8601_utc(unix_now()));
    }

    fn log_err(&mut self, message: &str) {
        eprintln!("{message}");
    }

    fn now_secs(&self) -> u64 {
        self.started.elapsed().as_secs()
    }

    fn sleep(&mut self, secs: u64) {
        std::thread::sleep(Duration::from_secs(secs));
    }

    fn git_fetch(&mut self, prune: bool) -> HostResult<()> {
        let remote = self.cfg.remote.clone();
        let mut args = vec!["fetch", "--quiet"];
        if prune {
            args.push("--prune");
        }
        args.push(&remote);
        self.git(&args).map(drop)
    }

    fn remote_tracking(&mut self, branch: &str) -> HostResult<Option<String>> {
        let name = format!("refs/remotes/{}/{branch}", self.cfg.remote);
        let out = self.run("git", &["rev-parse", "--verify", "-q", &name])?;
        Ok(out.status.success().then(|| text(&out.stdout)))
    }

    fn ls_remote(&mut self, branch: &str) -> HostResult<Option<String>> {
        let name = format!("refs/heads/{branch}");
        let out = self.git(&["ls-remote", &self.cfg.remote.clone(), &name])?;
        Ok(out
            .split_whitespace()
            .next()
            .filter(|sha| !sha.is_empty())
            .map(str::to_owned))
    }

    fn checkout_detached_remote(&mut self, branch: &str) -> HostResult<()> {
        let name = format!("refs/remotes/{}/{branch}", self.cfg.remote);
        self.git(&["checkout", "--quiet", "--detach", &name])
            .map(drop)
    }

    fn head_sha(&mut self) -> HostResult<String> {
        self.git(&["rev-parse", "HEAD"])
    }

    fn short_sha(&mut self, sha: &str) -> HostResult<String> {
        self.git(&["rev-parse", "--short", sha])
    }

    fn merge_pr(&mut self, head: &str, message: &str) -> HostResult<Result<(), String>> {
        let out = self.run(
            "git",
            &[
                "merge",
                "--quiet",
                "--no-ff",
                "--no-edit",
                "-m",
                message,
                head,
            ],
        )?;
        if out.status.success() {
            return Ok(Ok(()));
        }
        // Nothing to abort when the merge never started; either way the tree is clean.
        let _ = self.run("git", &["merge", "--abort"]);
        Ok(Err(text(&out.stderr)))
    }

    fn is_on_base(&mut self, sha: &str) -> HostResult<bool> {
        let base = format!("refs/remotes/{}/{}", self.cfg.remote, self.cfg.base);
        let out = self.run("git", &["merge-base", "--is-ancestor", sha, &base])?;
        // Any failure reads as "not there", as in the bash train: the rules
        // after this one then decide about the PR.
        Ok(out.status.success())
    }

    fn try_merge_onto_base(&mut self, head: &str) -> HostResult<TrialMerge> {
        let base = format!("refs/remotes/{}/{}", self.cfg.remote, self.cfg.base);
        let out = self.run(
            "git",
            &["merge-tree", "--write-tree", "--name-only", &base, head],
        )?;
        // Any other answer than a clean merge (a conflict, or a git too old
        // for --write-tree) counts as a conflict, so the PR gets its label
        // rather than stay queued though it may never merge.
        Ok(if out.status.success() {
            TrialMerge::Clean
        } else {
            TrialMerge::Conflict(clashing_files(&String::from_utf8_lossy(&out.stdout)))
        })
    }

    fn push_train(&mut self, branch: &str) -> HostResult<()> {
        let dst = format!("HEAD:refs/heads/{branch}");
        self.git(&["push", "--quiet", "--force", &self.cfg.remote.clone(), &dst])
            .map(drop)
    }

    fn push_land(&mut self, sha: &str, branch: &str) -> HostResult<Result<(), String>> {
        let refspec = format!("{sha}:refs/heads/{branch}");
        let out = self.run(
            "git",
            &["push", "--quiet", &self.cfg.remote.clone(), &refspec],
        )?;
        if out.status.success() {
            return Ok(Ok(()));
        }
        let mut both = text(&out.stdout);
        let err = text(&out.stderr);
        if !both.is_empty() && !err.is_empty() {
            both.push('\n');
        }
        both.push_str(&err);
        Ok(Err(both))
    }

    fn delete_remote_branch(&mut self, branch: &str, expected: Option<&str>) -> HostResult<()> {
        let remote = self.cfg.remote.clone();
        let lease = expected.map(|sha| format!("--force-with-lease=refs/heads/{branch}:{sha}"));
        let mut args = vec!["push", "--quiet"];
        if let Some(lease) = &lease {
            args.push(lease);
        }
        args.extend([remote.as_str(), "--delete", branch]);
        self.git(&args).map(drop)
    }

    fn gate(&mut self, number: u64, head: &str) -> HostResult<Gate> {
        let out = self.run(
            self.helper("merge-train-gate.sh")
                .to_str()
                .unwrap_or("merge-train-gate.sh"),
            &[&number.to_string(), head],
        )?;
        let mut said = text(&out.stdout);
        let err = text(&out.stderr);
        if !said.is_empty() && !err.is_empty() {
            said.push('\n');
        }
        said.push_str(&err);
        Ok(if out.status.success() {
            Gate::Authorised(said)
        } else {
            Gate::Denied(said)
        })
    }

    fn has_fixups(&mut self, head: &str) -> HostResult<bool> {
        let range = self.range(head);
        let out = self.run(
            self.helper("check-no-fixups.sh")
                .to_str()
                .unwrap_or("check-no-fixups.sh"),
            &[&range],
        )?;
        Ok(!out.status.success())
    }

    fn has_unsigned(&mut self, head: &str) -> HostResult<bool> {
        let range = self.range(head);
        let out = self.run(
            self.helper("verify-signed.sh")
                .to_str()
                .unwrap_or("verify-signed.sh"),
            &[&range],
        )?;
        Ok(!out.status.success())
    }

    fn list_ready_prs(&mut self, label: &str) -> HostResult<Vec<PullRequest>> {
        let base = self.cfg.base.clone();
        self.json(&[
            "pr",
            "list",
            "--base",
            &base,
            "--state",
            "open",
            "--label",
            label,
            "--limit",
            "100",
            "--json",
            "number,title,headRefName,headRefOid,isDraft,labels,isCrossRepository",
        ])
    }

    fn check_runs(&mut self, sha: &str) -> HostResult<Vec<CheckRun>> {
        let endpoint = format!("repos/{{owner}}/{{repo}}/commits/{sha}/check-runs?per_page=100");
        let runs: CheckRuns = self.json(&["api", &endpoint])?;
        Ok(runs.check_runs)
    }

    fn pr_comment(&mut self, number: u64, body: &str) -> HostResult<()> {
        self.gh(&["pr", "comment", &number.to_string(), "--body", body])
            .map(drop)
    }

    fn pr_comments(&mut self, number: u64) -> HostResult<Vec<String>> {
        let args = ["pr", "view", &number.to_string(), "--json", "comments"];
        let out = self.gh(&args)?;
        // Read every JSON value in the answer, as `jq` does, so a stream of
        // several still yields all comments.
        let mut bodies = Vec::new();
        for doc in serde_json::Deserializer::from_str(&out).into_iter::<Comments>() {
            let doc = doc
                .map_err(|e| HostError(format!("gh {}: unreadable answer: {e}", args.join(" "))))?;
            bodies.extend(doc.comments.into_iter().map(|c| c.body));
        }
        Ok(bodies)
    }

    fn add_label(&mut self, number: u64, label: &str) -> HostResult<()> {
        self.gh(&["pr", "edit", &number.to_string(), "--add-label", label])
            .map(drop)
    }

    fn remove_label(&mut self, number: u64, label: &str) -> HostResult<()> {
        self.gh(&["pr", "edit", &number.to_string(), "--remove-label", label])
            .map(drop)
    }

    fn set_base(&mut self, number: u64, base: &str) -> HostResult<()> {
        self.gh(&["pr", "edit", &number.to_string(), "--base", base])
            .map(drop)
    }

    fn find_open_pr_by_head(&mut self, branch: &str) -> HostResult<Option<u64>> {
        let base = self.cfg.base.clone();
        let rows: Vec<Number> = self.json(&[
            "pr", "list", "--head", branch, "--base", &base, "--state", "open", "--json", "number",
        ])?;
        Ok(rows.first().map(|r| r.number))
    }

    fn create_pr(&mut self, head: &str, title: &str, body: &str) -> HostResult<u64> {
        let base = self.cfg.base.clone();
        self.gh(&[
            "pr", "create", "--base", &base, "--head", head, "--title", title, "--body", body,
        ])?;
        let found: Number = self.json(&["pr", "view", head, "--json", "number"])?;
        Ok(found.number)
    }

    fn edit_pr(&mut self, number: u64, title: &str, body: &str) -> HostResult<()> {
        self.gh(&[
            "pr",
            "edit",
            &number.to_string(),
            "--title",
            title,
            "--body",
            body,
        ])
        .map(drop)
    }

    fn pr_url(&mut self, number: u64) -> HostResult<String> {
        let found: Url = self.json(&["pr", "view", &number.to_string(), "--json", "url"])?;
        Ok(found.url)
    }

    fn open_prs_with_base(&mut self, branch: &str) -> HostResult<Vec<u64>> {
        let rows: Vec<Number> = self.json(&[
            "pr", "list", "--base", branch, "--state", "open", "--json", "number",
        ])?;
        Ok(rows.into_iter().map(|r| r.number).collect())
    }

    fn failed_run_ids(&mut self, sha: &str) -> HostResult<Vec<u64>> {
        let rows: Vec<RunRow> = self.json(&[
            "run",
            "list",
            "--commit",
            sha,
            "--json",
            "databaseId,conclusion",
        ])?;
        Ok(rows
            .into_iter()
            .filter(|r| r.conclusion.as_deref() == Some("failure"))
            .map(|r| r.database_id)
            .collect())
    }

    fn rerun_failed(&mut self, run_id: u64) -> HostResult<()> {
        self.gh(&["run", "rerun", &run_id.to_string(), "--failed"])
            .map(drop)
    }
}

/// What the start-up guards found.
pub struct Preflight {
    pub require_signed: bool,
    /// Holds the run lock for as long as it lives.
    pub lock: std::fs::File,
}

pub enum Start {
    Ready(Preflight),
    /// Another run holds the lock: exit 0 quietly.
    LockHeld,
}

/// The work-safety guards, in the bash train's order and wording.
pub fn preflight(host: &mut SysHost) -> Result<Start, String> {
    for helper in HELPERS {
        let path = host.helper(helper);
        if !is_executable(&path) {
            return Err(format!(
                "helper script missing or not executable: {} (install merge-train.sh together with its scripts directory)",
                path.display()
            ));
        }
    }

    let worktree = host
        .cfg
        .worktree
        .clone()
        .or_else(|| host.git(&["rev-parse", "--show-toplevel"]).ok())
        .unwrap_or_default();
    if worktree.is_empty() || std::env::set_current_dir(&worktree).is_err() {
        let shown = if worktree.is_empty() {
            "<empty>"
        } else {
            &worktree
        };
        return Err(format!("QUEUE_WORKTREE is not a valid directory: {shown}"));
    }

    if host.git(&["rev-parse", "--is-inside-work-tree"]).is_err() {
        return Err(format!("not inside a git repository: {worktree}"));
    }

    let remote = host.cfg.remote.clone();
    if host.git(&["remote", "get-url", &remote]).is_err() {
        return Err(format!("no '{remote}' remote configured in {worktree}"));
    }

    let dirty = host
        .git(&["status", "--porcelain", "--untracked-files=no"])
        .map_err(|e| e.0)?;
    if !dirty.is_empty() {
        return Err(format!(
            "{worktree} has uncommitted changes; the merge train needs a dedicated clean checkout"
        ));
    }

    if host.cfg.allowed_repos.is_empty() {
        return Err("QUEUE_ALLOWED_REPOS is empty; refusing to run".to_owned());
    }

    let require_signed = match host.cfg.require_signed {
        Some(value) => value,
        None => host
            .git(&["config", "--type=bool", "--get", "commit.gpgsign"])
            .is_ok_and(|v| v == "true"),
    };

    #[derive(Deserialize)]
    struct Owner {
        login: String,
    }
    #[derive(Deserialize)]
    struct RepoView {
        #[serde(rename = "nameWithOwner")]
        name_with_owner: String,
        owner: Owner,
    }
    let view: RepoView = host
        .json(&["repo", "view", "--json", "nameWithOwner,owner"])
        .map_err(|e| e.0)?;

    if view.owner.login != REQUIRED_OWNER {
        return Err(format!(
            "repository owner '{}' is not '{REQUIRED_OWNER}'; refusing to run",
            view.owner.login
        ));
    }
    if !host.cfg.allowed_repos.contains(&view.name_with_owner) {
        return Err(format!(
            "repository '{}' is not in QUEUE_ALLOWED_REPOS ({}); refusing to run",
            view.name_with_owner,
            host.cfg.allowed_repos.join(" ")
        ));
    }

    let common = host
        .git(&["rev-parse", "--git-common-dir"])
        .map_err(|e| e.0)?;
    let lock_path = Path::new(&common).join("merge-train.lock");
    let lock = std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(false)
        .open(&lock_path)
        .map_err(|e| format!("cannot open {}: {e}", lock_path.display()))?;
    match lock.try_lock() {
        Ok(()) => Ok(Start::Ready(Preflight {
            require_signed,
            lock,
        })),
        Err(std::fs::TryLockError::WouldBlock) => Ok(Start::LockHeld),
        Err(std::fs::TryLockError::Error(e)) => {
            Err(format!("cannot lock {}: {e}", lock_path.display()))
        }
    }
}

fn is_executable(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt as _;
    std::fs::metadata(path).is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_clashing_files_up_to_the_blank_line() {
        assert_eq!(
            clashing_files("tree\na.txt\ndir/b c.txt\n\nAuto-merging a.txt\n"),
            vec!["a.txt", "dir/b c.txt"]
        );
    }

    #[test]
    fn no_output_names_no_clashing_files() {
        assert!(clashing_files("").is_empty());
    }

    #[test]
    fn formats_the_epoch() {
        assert_eq!(iso8601_utc(0), "1970-01-01T00:00:00Z");
    }

    #[test]
    fn formats_a_known_instant() {
        // 2026-12-05T01:14:03Z
        assert_eq!(iso8601_utc(1_796_433_243), "2026-12-05T01:14:03Z");
    }

    #[test]
    fn formats_a_leap_day() {
        assert_eq!(iso8601_utc(1_709_164_800), "2024-02-29T00:00:00Z");
    }

    #[test]
    fn recognises_transient_github_errors() {
        assert!(is_transient(
            "HTTP 504: 504 Gateway Timeout (https://api.github.com)"
        ));
        assert!(is_transient("HTTP 502: Bad Gateway"));
        assert!(is_transient("error: status code: 503"));
        assert!(is_transient("Service Unavailable"));
    }

    #[test]
    fn does_not_retry_client_errors() {
        assert!(!is_transient("HTTP 404: Not Found"));
        assert!(!is_transient("HTTP 403: Resource not accessible"));
        assert!(!is_transient("HTTP 5"));
    }
}
