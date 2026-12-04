//! Picks which open PRs the train considers, as the jq filter in
//! `merge-train.sh` does.

use serde::Deserialize;

#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct Label {
    pub name: String,
}

/// One entry of `gh pr list --json ...`.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct PullRequest {
    pub number: u64,
    pub title: String,
    pub head_ref_name: String,
    pub head_ref_oid: String,
    pub is_draft: bool,
    pub is_cross_repository: bool,
    #[serde(default)]
    pub labels: Vec<Label>,
}

/// Labels that take a PR off the train.
#[derive(Debug, Clone)]
pub struct BlockingLabels {
    pub hold: String,
    pub conflict: String,
    pub failed: String,
}

impl PullRequest {
    fn has_label(&self, name: &str) -> bool {
        self.labels.iter().any(|label| label.name == name)
    }
}

/// Drafts, fork PRs and PRs carrying a blocking label are left out. The
/// rest come back in ascending PR number, the order they board the train.
pub fn select(prs: &[PullRequest], blocking: &BlockingLabels) -> Vec<PullRequest> {
    let mut picked: Vec<PullRequest> = prs
        .iter()
        .filter(|pr| !pr.is_draft && !pr.is_cross_repository)
        .filter(|pr| {
            !(pr.has_label(&blocking.hold)
                || pr.has_label(&blocking.conflict)
                || pr.has_label(&blocking.failed))
        })
        .cloned()
        .collect();
    picked.sort_by_key(|pr| pr.number);
    picked
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    fn blocking() -> BlockingLabels {
        BlockingLabels {
            hold: "queue:hold".into(),
            conflict: "queue:conflict".into(),
            failed: "queue:failed".into(),
        }
    }

    fn pr(number: u64, labels: &[&str]) -> PullRequest {
        PullRequest {
            number,
            title: format!("PR {number}"),
            head_ref_name: format!("branch-{number}"),
            head_ref_oid: "0".repeat(40),
            is_draft: false,
            is_cross_repository: false,
            labels: labels.iter().map(|l| Label { name: (*l).into() }).collect(),
        }
    }

    fn numbers(prs: &[PullRequest]) -> Vec<u64> {
        prs.iter().map(|p| p.number).collect()
    }

    #[test]
    fn orders_by_pr_number() {
        let prs = [pr(9, &[]), pr(2, &[]), pr(5, &[])];
        assert_eq!(numbers(&select(&prs, &blocking())), vec![2, 5, 9]);
    }

    #[test]
    fn drops_drafts() {
        let mut draft = pr(1, &[]);
        draft.is_draft = true;
        assert!(select(&[draft], &blocking()).is_empty());
    }

    #[test]
    fn drops_fork_prs() {
        let mut fork = pr(1, &[]);
        fork.is_cross_repository = true;
        assert!(select(&[fork], &blocking()).is_empty());
    }

    #[test]
    fn each_blocking_label_drops_the_pr() {
        for label in ["queue:hold", "queue:conflict", "queue:failed"] {
            assert!(
                select(&[pr(1, &[label])], &blocking()).is_empty(),
                "{label}"
            );
        }
    }

    #[test]
    fn an_unrelated_label_does_not_block() {
        let prs = [pr(1, &["queue:ready", "bug"])];
        assert_eq!(numbers(&select(&prs, &blocking())), vec![1]);
    }

    #[test]
    fn a_blocking_label_among_others_still_blocks() {
        let prs = [pr(1, &["queue:ready", "queue:hold"])];
        assert!(select(&prs, &blocking()).is_empty());
    }

    #[test]
    fn parses_the_gh_json_shape() {
        let json = r#"[{"number":4,"title":"t","headRefName":"b","headRefOid":"abc",
            "isDraft":false,"isCrossRepository":false,"labels":[{"name":"queue:ready"}]}]"#;
        let prs: Vec<PullRequest> = serde_json::from_str(json).unwrap();
        assert_eq!(numbers(&select(&prs, &blocking())), vec![4]);
    }
}
