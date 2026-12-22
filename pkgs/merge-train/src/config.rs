//! Run settings, read once at startup from the same `QUEUE_*` variables
//! the bash train uses.

pub const READY_LABEL: &str = "queue:ready";
pub const HOLD_LABEL: &str = "queue:hold";
pub const CONFLICT_LABEL: &str = "queue:conflict";
pub const FAILED_LABEL: &str = "queue:failed";
pub const REQUIRED_OWNER: &str = "alisonjenkins";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Config {
    pub worktree: Option<String>,
    pub remote: String,
    pub base: String,
    pub batch_max: usize,
    pub allowed_repos: Vec<String>,
    pub required_checks: Vec<String>,
    /// Checks that must have run and passed on the train itself.
    pub train_must_run: Vec<String>,
    pub train_branch: String,
    pub poll_interval: u64,
    pub checks_register_timeout: u64,
    pub ci_timeout: u64,
    pub max_rebuilds: u32,
    /// How many times one run reads the queue (1: one pass only).
    pub max_passes: u32,
    pub gh_retries: u32,
    pub gh_retry_delay: u64,
    /// `None` means follow `commit.gpgsign`.
    pub require_signed: Option<bool>,
    pub script_dir: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum ConfigError {
    #[error("{var} must be a non-negative whole number, got '{value}'")]
    NotANumber { var: &'static str, value: String },
    #[error("QUEUE_REQUIRE_SIGNED must be 'true', 'false' or unset, got '{0}'")]
    RequireSigned(String),
    #[error("QUEUE_MAX_PASSES must be a positive number, got '{0}'")]
    MaxPasses(String),
}

impl Config {
    /// `lookup` returns the value of an environment variable. Variables
    /// that are set but empty count as set, as in the bash `${VAR:-}`
    /// forms that the train uses for strings.
    pub fn from_lookup(lookup: impl Fn(&str) -> Option<String>) -> Result<Self, ConfigError> {
        let text = |var: &str, default: &str| -> String {
            match lookup(var) {
                Some(value) if !value.is_empty() => value,
                _ => default.to_owned(),
            }
        };
        let number = |var: &'static str, default: u64| -> Result<u64, ConfigError> {
            match lookup(var) {
                Some(value) if !value.is_empty() => value
                    .parse()
                    .map_err(|_| ConfigError::NotANumber { var, value }),
                _ => Ok(default),
            }
        };
        let words = |var: &str| -> Vec<String> {
            lookup(var)
                .unwrap_or_default()
                .split_whitespace()
                .map(str::to_owned)
                .collect()
        };

        let require_signed = match lookup("QUEUE_REQUIRE_SIGNED").as_deref() {
            None | Some("") => None,
            Some("true") => Some(true),
            Some("false") => Some(false),
            Some(other) => return Err(ConfigError::RequireSigned(other.to_owned())),
        };

        // Zero passes would read as "nothing to land" for ever, so it is refused.
        let max_passes = match lookup("QUEUE_MAX_PASSES") {
            Some(value) if !value.is_empty() => match value.parse::<u32>() {
                Ok(passes) if passes > 0 => passes,
                _ => return Err(ConfigError::MaxPasses(value)),
            },
            _ => 5,
        };

        Ok(Self {
            worktree: lookup("QUEUE_WORKTREE").filter(|w| !w.is_empty()),
            remote: text("QUEUE_REMOTE", "origin"),
            base: text("QUEUE_BASE", "main"),
            batch_max: usize::try_from(number("QUEUE_BATCH_MAX", 8)?).unwrap_or(usize::MAX),
            allowed_repos: words("QUEUE_ALLOWED_REPOS"),
            required_checks: words("QUEUE_REQUIRED_CHECKS"),
            // Check names can hold spaces and commas.
            train_must_run: lookup("QUEUE_TRAIN_MUST_RUN")
                .unwrap_or_default()
                .split('|')
                .map(str::trim)
                .filter(|name| !name.is_empty())
                .map(str::to_owned)
                .collect(),
            train_branch: text("QUEUE_TRAIN_BRANCH", "queue/train"),
            poll_interval: number("QUEUE_POLL_INTERVAL", 30)?,
            checks_register_timeout: number("QUEUE_CHECKS_REGISTER_TIMEOUT", 600)?,
            ci_timeout: number("QUEUE_CI_TIMEOUT", 10800)?,
            max_rebuilds: u32::try_from(number("QUEUE_MAX_REBUILDS", 3)?).unwrap_or(u32::MAX),
            max_passes,
            gh_retries: u32::try_from(number("QUEUE_GH_RETRIES", 4)?).unwrap_or(u32::MAX),
            gh_retry_delay: number("QUEUE_GH_RETRY_DELAY", 15)?,
            require_signed,
            script_dir: lookup("QUEUE_SCRIPT_DIR").filter(|d| !d.is_empty()),
        })
    }

    pub fn from_env() -> Result<Self, ConfigError> {
        Self::from_lookup(|var| std::env::var(var).ok())
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    fn cfg(pairs: &[(&str, &str)]) -> Result<Config, ConfigError> {
        let map: HashMap<String, String> = pairs
            .iter()
            .map(|(k, v)| ((*k).to_owned(), (*v).to_owned()))
            .collect();
        Config::from_lookup(|var| map.get(var).cloned())
    }

    #[test]
    fn defaults_match_the_bash_train() {
        let c = cfg(&[]).unwrap();
        assert_eq!(c.remote, "origin");
        assert_eq!(c.base, "main");
        assert_eq!(c.batch_max, 8);
        assert_eq!(c.train_branch, "queue/train");
        assert_eq!(c.poll_interval, 30);
        assert_eq!(c.checks_register_timeout, 600);
        assert_eq!(c.ci_timeout, 10800);
        assert_eq!(c.max_rebuilds, 3);
        assert_eq!(c.gh_retries, 4);
        assert_eq!(c.gh_retry_delay, 15);
        assert_eq!(c.require_signed, None);
        assert!(c.allowed_repos.is_empty());
        assert!(c.train_must_run.is_empty());
    }

    #[test]
    fn train_must_run_is_split_on_bars_so_names_keep_their_spaces() {
        let c = cfg(&[("QUEUE_TRAIN_MUST_RUN", "full ci | deny (a, b)|")]).unwrap();
        assert_eq!(c.train_must_run, vec!["full ci", "deny (a, b)"]);
    }

    #[test]
    fn reads_overrides_and_word_lists() {
        let c = cfg(&[
            ("QUEUE_BATCH_MAX", "2"),
            ("QUEUE_ALLOWED_REPOS", "a/b c/d"),
            ("QUEUE_REQUIRED_CHECKS", "build  test"),
            ("QUEUE_BASE", "trunk"),
        ])
        .unwrap();
        assert_eq!(c.batch_max, 2);
        assert_eq!(c.allowed_repos, vec!["a/b", "c/d"]);
        assert_eq!(c.required_checks, vec!["build", "test"]);
        assert_eq!(c.base, "trunk");
    }

    #[test]
    fn an_empty_value_falls_back_to_the_default() {
        assert_eq!(cfg(&[("QUEUE_BASE", "")]).unwrap().base, "main");
    }

    #[test]
    fn a_non_number_is_refused_by_name() {
        let err = cfg(&[("QUEUE_POLL_INTERVAL", "soon")]).unwrap_err();
        assert_eq!(
            err,
            ConfigError::NotANumber {
                var: "QUEUE_POLL_INTERVAL",
                value: "soon".into()
            }
        );
    }

    #[test]
    fn require_signed_takes_true_false_or_nothing() {
        assert_eq!(
            cfg(&[("QUEUE_REQUIRE_SIGNED", "true")])
                .unwrap()
                .require_signed,
            Some(true)
        );
        assert_eq!(
            cfg(&[("QUEUE_REQUIRE_SIGNED", "false")])
                .unwrap()
                .require_signed,
            Some(false)
        );
        assert_eq!(
            cfg(&[("QUEUE_REQUIRE_SIGNED", "maybe")]).unwrap_err(),
            ConfigError::RequireSigned("maybe".into())
        );
    }

    #[test]
    fn max_passes_defaults_to_five_and_must_be_positive() {
        assert_eq!(cfg(&[]).unwrap().max_passes, 5);
        assert_eq!(cfg(&[("QUEUE_MAX_PASSES", "2")]).unwrap().max_passes, 2);
        for bad in ["0", "-1", "two"] {
            assert_eq!(
                cfg(&[("QUEUE_MAX_PASSES", bad)]).unwrap_err().to_string(),
                format!("QUEUE_MAX_PASSES must be a positive number, got '{bad}'")
            );
        }
    }
}
