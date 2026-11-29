//! `update-policy check`: every source of code has a tier, every Action
//! outside the `own` tier is pinned to a commit, and every flake input that
//! follows a release branch follows the same release as nixpkgs.

use crate::date::Date;
use crate::lock::LockedInput;
use crate::release::{release_of, MAIN_INPUT};
use crate::sources::Sources;
use crate::workflows::ActionUse;
use std::fmt;

pub const OWN_TIER: &str = "own";
const POLICY: &str = "docs/update-policy.md";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Severity {
    Error,
    Warning,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Finding {
    pub severity: Severity,
    pub message: String,
}

impl fmt::Display for Finding {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let label = match self.severity {
            Severity::Error => "error",
            Severity::Warning => "warning",
        };
        write!(f, "{label}: {}", self.message)
    }
}

fn error(message: String) -> Finding {
    Finding { severity: Severity::Error, message }
}

fn warning(message: String) -> Finding {
    Finding { severity: Severity::Warning, message }
}

/// Suggests the narrowest pattern for a key: `kind:owner/repo` style keys
/// keep their first two path segments.
pub fn suggested_pattern(key: &str) -> String {
    match key.split_once(':') {
        Some((kind @ ("github" | "action"), path)) => {
            let mut segs = path.split('/');
            match (segs.next(), segs.next()) {
                (Some(o), Some(r)) => format!("{kind}:{o}/{r}"),
                _ => key.to_string(),
            }
        }
        _ => key.to_string(),
    }
}

pub fn check(sources: &Sources, inputs: &[LockedInput], actions: &[ActionUse], today: Date) -> Vec<Finding> {
    let mut out = Vec::new();

    for input in inputs {
        let Some(key) = &input.key else { continue };
        if sources.resolve(key).is_none() {
            out.push(error(format!(
                "flake input `{}` ({}) has no trust tier. Add {{\"match\": \"{}\", \"tier\": \"...\"}} to pins/sources.json; tiers are described in {POLICY}",
                input.via,
                input.original,
                suggested_pattern(key),
            )));
        }
    }

    for a in actions {
        let key = a.key();
        match sources.resolve(&key) {
            None => out.push(error(format!(
                "{}:{}: action `{}` has no trust tier. Add {{\"match\": \"{}\", \"tier\": \"...\"}} to pins/sources.json; tiers are described in {POLICY}",
                a.file, a.line, a.repo, suggested_pattern(&key),
            ))),
            Some(entry) if entry.tier != OWN_TIER && !a.is_pinned() => out.push(error(format!(
                "{}:{}: action `{}` is referenced as `@{}`, which can move. Pin it to a full commit SHA (`{}@<40-hex sha> # {}`); only the `own` tier may use a branch or tag",
                a.file,
                a.line,
                a.repo,
                if a.reference.is_empty() { "<nothing>" } else { &a.reference },
                a.repo,
                if a.reference.is_empty() { "<tag>" } else { &a.reference },
            ))),
            Some(_) => {}
        }
    }

    for x in sources.exceptions() {
        let info = x.exception.as_ref().expect("exceptions carry their info");
        let left = today.days_until(info.review_by);
        if left < 0 {
            out.push(warning(format!(
                "exception `{}` (tier `{}`) passed its review date {} ({} days ago): re-check it and move `review_by` forward, or remove it. Reason given: {}",
                x.pattern.as_str(), x.tier, info.review_by, -left, info.reason,
            )));
        }
    }

    out.extend(check_releases(sources, inputs, today));
    out
}

/// How to fix an input on the wrong release. A root input is fixed in
/// flake.nix; a nested one belongs to the flake that pulls it in.
fn release_fix(input: &LockedInput, reference: &str, have: &str, want: &str) -> String {
    let new_ref = reference.replacen(have, want, 1);
    match input.via.split_once('/') {
        None => format!(
            "change its ref to `{new_ref}` in flake.nix and run `nix flake update {}`",
            input.via
        ),
        Some((owner, _)) => format!(
            "it comes from the `{owner}` flake: move that flake to {want} and run `nix flake update {owner}`, or set `inputs.{}.url` to the `{new_ref}` branch in flake.nix",
            input.via.replace('/', ".inputs."),
        ),
    }
}

/// Every input whose ref names a release (`release-26.05`, `nixos-26.05`,
/// ...) must name the release the root `nixpkgs` input follows, unless
/// `release_exceptions` in pins/sources.json allows it with a reason.
/// The root `nixpkgs` input, whatever path `via` recorded for its node.
fn is_main(input: &LockedInput) -> bool {
    input.via == MAIN_INPUT || input.root_names.iter().any(|n| n == MAIN_INPUT)
}

fn check_releases(sources: &Sources, inputs: &[LockedInput], today: Date) -> Vec<Finding> {
    let mut out = Vec::new();
    let expected = inputs
        .iter()
        .find(|i| is_main(i))
        .and_then(|i| i.reference.as_deref())
        .and_then(release_of);
    let exceptions = sources.release_exceptions();

    if let Some(want) = expected {
        for input in inputs.iter().filter(|i| !is_main(i)) {
            let Some(reference) = input.reference.as_deref() else {
                continue;
            };
            let Some(have) = release_of(reference) else {
                continue;
            };
            if have == want
                || exceptions
                    .iter()
                    .any(|x| x.input == input.via && x.release == have)
            {
                continue;
            }
            out.push(error(format!(
                "flake input `{}` follows release {have} (ref `{reference}`), but `{MAIN_INPUT}` follows {want}. Fix: {}. If it must stay on {have}, add {{\"input\": \"{}\", \"release\": \"{have}\", \"reason\": \"...\", \"review_by\": \"YYYY-MM-DD\"}} to `release_exceptions` in pins/sources.json; see {POLICY}",
                input.via,
                release_fix(input, reference, have, want),
                input.via,
            )));
        }
    }

    for x in exceptions {
        let current = inputs.iter().find(|i| i.via == x.input);
        let release = current
            .and_then(|i| i.reference.as_deref())
            .and_then(release_of);
        match (current, release) {
            (None, _) => out.push(error(format!(
                "release exception for `{}` names no flake input in flake.lock; remove it from `release_exceptions` in pins/sources.json",
                x.input
            ))),
            (Some(_), Some(r)) if r == x.release && Some(r) != expected => {}
            (Some(_), r) => out.push(error(format!(
                "release exception for `{}` allows release {}, but the input now follows {}; it is no longer needed, so remove it from `release_exceptions` in pins/sources.json (or change `release` if the new release is also deliberate)",
                x.input,
                x.release,
                r.unwrap_or("no release"),
            ))),
        }
        let left = today.days_until(x.review_by);
        if left < 0 {
            out.push(warning(format!(
                "release exception for `{}` (release {}) passed its review date {} ({} days ago): re-check it and move `review_by` forward, or remove it. Reason given: {}",
                x.input, x.release, x.review_by, -left, x.reason,
            )));
        }
    }

    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sources() -> Sources {
        Sources::parse(
            r#"{"schema": 1,
                "tiers": {
                  "own": {"cooldown_days": 0, "automerge": true, "description": "o"},
                  "core": {"cooldown_days": 3, "automerge": true, "description": "c"}
                },
                "sources": [
                  {"match": "github:nixos/nixpkgs", "tier": "core"},
                  {"match": "github:alisonjenkins/*", "tier": "own"},
                  {"match": "action:actions/*", "tier": "core"},
                  {"match": "action:alisonjenkins/*", "tier": "own"}
                ],
                "exceptions": [
                  {"match": "github:old/thing", "tier": "core", "reason": "trial", "review_by": "2026-11-01"},
                  {"match": "github:new/thing", "tier": "core", "reason": "trial", "review_by": "2026-11-20"}
                ]}"#,
        )
        .unwrap()
    }

    fn input(via: &str, key: Option<&str>) -> LockedInput {
        LockedInput {
            node: via.into(),
            via: via.into(),
            key: key.map(str::to_string),
            original: "type=github".into(),
            reference: None,
            root_names: if via.contains('/') { Vec::new() } else { vec![via.into()] },
        }
    }

    fn on(via: &str, reference: &str) -> LockedInput {
        LockedInput { reference: Some(reference.into()), ..input(via, None) }
    }

    fn release_sources(exceptions: &str) -> Sources {
        Sources::parse(&format!(
            r#"{{"schema": 1, "tiers": {{"core": {{"cooldown_days": 3, "automerge": true, "description": "c"}}}},
                "sources": [], "release_exceptions": [{exceptions}]}}"#
        ))
        .unwrap()
    }

    fn messages(got: &[Finding]) -> Vec<String> {
        got.iter().map(ToString::to_string).collect()
    }

    fn action(repo: &str, reference: &str) -> ActionUse {
        ActionUse { file: ".github/workflows/x.yaml".into(), line: 3, repo: repo.into(), reference: reference.into() }
    }

    const SHA: &str = "3d3c42e5aac5ba805825da76410c181273ba90b1";
    fn today() -> Date {
        Date::parse("2026-11-20").unwrap()
    }

    #[test]
    fn clean_repo_has_only_the_expired_exception_warning() {
        let got = check(
            &sources(),
            &[input("nixpkgs", Some("github:nixos/nixpkgs")), input("local", None), input("mine", Some("github:alisonjenkins/x"))],
            &[action("actions/checkout", SHA), action("alisonjenkins/act", "main")],
            today(),
        );
        assert_eq!(got.len(), 1, "{got:#?}");
        assert_eq!(got[0].severity, Severity::Warning);
        assert_eq!(
            got[0].to_string(),
            "warning: exception `github:old/thing` (tier `core`) passed its review date 2026-11-01 (19 days ago): re-check it and move `review_by` forward, or remove it. Reason given: trial"
        );
    }

    #[test]
    fn exception_due_today_is_not_yet_expired() {
        let got = check(&sources(), &[], &[], Date::parse("2026-11-01").unwrap());
        assert!(got.is_empty(), "{got:#?}");
    }

    #[test]
    fn untiered_input_is_an_error_with_a_fix() {
        let got = check(&sources(), &[input("stylix/base16", Some("github:senchopens/base16.nix"))], &[], today());
        let errors: Vec<_> = got.iter().filter(|f| f.severity == Severity::Error).collect();
        assert_eq!(errors.len(), 1);
        assert_eq!(
            errors[0].message,
            "flake input `stylix/base16` (type=github) has no trust tier. Add {\"match\": \"github:senchopens/base16.nix\", \"tier\": \"...\"} to pins/sources.json; tiers are described in docs/update-policy.md"
        );
    }

    #[test]
    fn untiered_and_unpinned_actions() {
        let got = check(
            &sources(),
            &[],
            &[action("fluxcd/flux2", "main"), action("actions/cache", "v4"), action("actions/x", "")],
            today(),
        );
        let errors: Vec<String> = got.iter().filter(|f| f.severity == Severity::Error).map(|f| f.message.clone()).collect();
        assert_eq!(errors.len(), 3, "{errors:#?}");
        assert!(errors[0].starts_with(".github/workflows/x.yaml:3: action `fluxcd/flux2` has no trust tier"));
        assert!(errors[0].contains("\"match\": \"action:fluxcd/flux2\""));
        assert_eq!(
            errors[1],
            ".github/workflows/x.yaml:3: action `actions/cache` is referenced as `@v4`, which can move. Pin it to a full commit SHA (`actions/cache@<40-hex sha> # v4`); only the `own` tier may use a branch or tag"
        );
        assert!(errors[2].contains("referenced as `@<nothing>`"));
        assert!(errors[2].contains("# <tag>"));
    }

    #[test]
    fn suggested_patterns() {
        assert_eq!(suggested_pattern("action:github/codeql-action"), "action:github/codeql-action");
        assert_eq!(suggested_pattern("github:a/b"), "github:a/b");
        assert_eq!(suggested_pattern("action:a/b/sub/path"), "action:a/b");
        assert_eq!(suggested_pattern("github:a/b/c"), "github:a/b");
        assert_eq!(suggested_pattern("github:a"), "github:a");
        assert_eq!(suggested_pattern("tarball:https://x/y"), "tarball:https://x/y");
        assert_eq!(suggested_pattern("gitlab:h/o/r"), "gitlab:h/o/r");
    }

    #[test]
    fn an_alias_of_the_root_nixpkgs_node_still_sets_the_release() {
        // `base` and `nixpkgs` lock to one node; the shortest-path walk
        // records it as `base`, so the root release must come from
        // root_names, not via.
        let main = LockedInput { root_names: vec!["base".into(), "nixpkgs".into()], ..on("base", "nixos-26.05") };
        let got = check_releases(&release_sources(""), &[main, on("stylix", "release-25.11")], today());
        assert_eq!(got.len(), 1, "{got:?}");
        assert!(got[0].message.contains("`stylix` follows release 25.11"), "{}", got[0].message);
        assert!(got[0].message.contains("`nixpkgs` follows 26.05"), "{}", got[0].message);
    }

    #[test]
    fn inputs_on_the_nixpkgs_release_or_on_no_release_pass() {
        let inputs = [
            on("nixpkgs", "nixos-26.05"),
            on("home-manager", "release-26.05"),
            on("darwin", "nix-darwin-26.05"),
            on("nixpkgs_stable", "nixos-26.05-small"),
            on("ali-neovim/nixvim", "nixos-26.05"),
            on("nixpkgs_unstable", "nixos-unstable"),
            on("niri", "main"),
            on("niks3", "v1.7.0"),
            input("disko", None),
        ];
        assert!(check_releases(&release_sources(""), &inputs, today()).is_empty());
    }

    #[test]
    fn root_input_on_another_release_names_the_fix() {
        let got = check_releases(
            &release_sources(""),
            &[on("nixpkgs", "nixos-26.05"), on("stylix", "release-25.11")],
            today(),
        );
        assert_eq!(
            messages(&got),
            ["error: flake input `stylix` follows release 25.11 (ref `release-25.11`), but `nixpkgs` follows 26.05. Fix: change its ref to `release-26.05` in flake.nix and run `nix flake update stylix`. If it must stay on 25.11, add {\"input\": \"stylix\", \"release\": \"25.11\", \"reason\": \"...\", \"review_by\": \"YYYY-MM-DD\"} to `release_exceptions` in pins/sources.json; see docs/update-policy.md"]
        );
    }

    #[test]
    fn nested_input_on_another_release_points_at_its_owner() {
        let got = check_releases(
            &release_sources(""),
            &[
                on("nixpkgs", "nixos-26.11"),
                on("ali-neovim/nixvim", "nixos-26.05"),
            ],
            today(),
        );
        assert_eq!(got.len(), 1, "{got:#?}");
        assert!(
            got[0].message.contains("Fix: it comes from the `ali-neovim` flake: move that flake to 26.11 and run `nix flake update ali-neovim`, or set `inputs.ali-neovim.inputs.nixvim.url` to the `nixos-26.11` branch in flake.nix."),
            "{}",
            got[0].message
        );
    }

    #[test]
    fn newer_release_is_also_a_mismatch() {
        let got = check_releases(
            &release_sources(""),
            &[
                on("nixpkgs", "nixpkgs-26.05-darwin"),
                on("home-manager", "release-26.11"),
            ],
            today(),
        );
        assert_eq!(got.len(), 1);
        assert!(got[0]
            .message
            .starts_with("flake input `home-manager` follows release 26.11"));
    }

    #[test]
    fn no_release_on_nixpkgs_checks_nothing() {
        for main in [on("nixpkgs", "nixos-unstable"), input("nixpkgs", None)] {
            let got = check_releases(
                &release_sources(""),
                &[main, on("stylix", "release-25.11")],
                today(),
            );
            assert!(got.is_empty(), "{got:#?}");
        }
        // Only the root input decides: a nested nixpkgs does not.
        let got = check_releases(
            &release_sources(""),
            &[
                on("x/nixpkgs", "nixos-26.05"),
                on("stylix", "release-25.11"),
            ],
            today(),
        );
        assert!(got.is_empty(), "{got:#?}");
    }

    const OLD: &str = r#"{"input": "nixpkgs_old", "release": "24.11", "reason": "old libvirt", "review_by": "2026-11-20"}"#;

    #[test]
    fn exception_allows_its_release_only() {
        let main = on("nixpkgs", "nixos-26.05");
        let ok = check_releases(
            &release_sources(OLD),
            &[main.clone(), on("nixpkgs_old", "nixos-24.11")],
            today(),
        );
        assert!(ok.is_empty(), "{ok:#?}");

        let got = check_releases(
            &release_sources(OLD),
            &[main, on("nixpkgs_old", "nixos-25.05")],
            today(),
        );
        assert_eq!(
            messages(&got),
            [
                "error: flake input `nixpkgs_old` follows release 25.05 (ref `nixos-25.05`), but `nixpkgs` follows 26.05. Fix: change its ref to `nixos-26.05` in flake.nix and run `nix flake update nixpkgs_old`. If it must stay on 25.05, add {\"input\": \"nixpkgs_old\", \"release\": \"25.05\", \"reason\": \"...\", \"review_by\": \"YYYY-MM-DD\"} to `release_exceptions` in pins/sources.json; see docs/update-policy.md",
                "error: release exception for `nixpkgs_old` allows release 24.11, but the input now follows 25.05; it is no longer needed, so remove it from `release_exceptions` in pins/sources.json (or change `release` if the new release is also deliberate)",
            ]
        );
    }

    #[test]
    fn exception_matches_by_input_path_not_source() {
        let got = check_releases(
            &release_sources(OLD),
            &[
                on("nixpkgs", "nixos-26.05"),
                on("nixpkgs_old", "nixos-24.11"),
                on("nixpkgs_stable", "nixos-24.11"),
            ],
            today(),
        );
        assert_eq!(got.len(), 1, "{got:#?}");
        assert!(got[0]
            .message
            .starts_with("flake input `nixpkgs_stable` follows release 24.11"));
    }

    #[test]
    fn stale_exceptions_are_errors() {
        let main = on("nixpkgs", "nixos-26.05");
        let gone = check_releases(&release_sources(OLD), std::slice::from_ref(&main), today());
        assert_eq!(
            messages(&gone),
            ["error: release exception for `nixpkgs_old` names no flake input in flake.lock; remove it from `release_exceptions` in pins/sources.json"]
        );
        for now in [
            on("nixpkgs_old", "nixos-26.05"),
            on("nixpkgs_old", "nixos-unstable"),
            input("nixpkgs_old", None),
        ] {
            let got = check_releases(&release_sources(OLD), &[main.clone(), now.clone()], today());
            assert_eq!(got.len(), 1, "{now:?}: {got:#?}");
            assert!(got[0].message.starts_with("release exception for `nixpkgs_old` allows release 24.11, but the input now follows"));
        }
        let unreleased = check_releases(
            &release_sources(OLD),
            &[main, input("nixpkgs_old", None)],
            today(),
        );
        assert!(
            unreleased[0].message.contains("now follows no release;"),
            "{unreleased:#?}"
        );
        // Without a nixpkgs release nothing is compared, yet an exception
        // that still matches its input is kept.
        let free = check_releases(
            &release_sources(OLD),
            &[on("nixpkgs_old", "nixos-24.11")],
            today(),
        );
        assert!(free.is_empty(), "{free:#?}");
    }

    #[test]
    fn expired_release_exception_warns() {
        let inputs = [
            on("nixpkgs", "nixos-26.05"),
            on("nixpkgs_old", "nixos-24.11"),
        ];
        assert!(check_releases(&release_sources(OLD), &inputs, today()).is_empty());
        let got = check_releases(
            &release_sources(OLD),
            &inputs,
            Date::parse("2026-11-23").unwrap(),
        );
        assert_eq!(
            messages(&got),
            ["warning: release exception for `nixpkgs_old` (release 24.11) passed its review date 2026-11-20 (3 days ago): re-check it and move `review_by` forward, or remove it. Reason given: old libvirt"]
        );
    }

    #[test]
    fn check_includes_release_findings() {
        let got = check(
            &release_sources(""),
            &[on("nixpkgs", "nixos-26.05"), on("stylix", "release-25.11")],
            &[],
            today(),
        );
        assert!(got.iter().any(|f| f.severity == Severity::Error
            && f.message
                .starts_with("flake input `stylix` follows release 25.11")));
    }

    #[test]
    fn findings_display_with_severity() {
        assert_eq!(error("x".into()).to_string(), "error: x");
        assert_eq!(warning("y".into()).to_string(), "warning: y");
    }
}
