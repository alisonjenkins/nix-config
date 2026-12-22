//! Text the train writes into the train PR, as `merge-train.sh` does.

/// `#1, #2, #3`, for the train PR title.
pub fn hash_list(numbers: &[u64]) -> String {
    numbers
        .iter()
        .map(|n| format!("#{n}"))
        .collect::<Vec<_>>()
        .join(", ")
}

/// `#1 #2 #3`, for log lines.
pub fn space_hash_list(numbers: &[u64]) -> String {
    numbers
        .iter()
        .map(|n| format!("#{n}"))
        .collect::<Vec<_>>()
        .join(" ")
}

pub fn train_title(numbers: &[u64]) -> String {
    format!("Merge train: {}", hash_list(numbers))
}

const TRAIN_BODY_FOOTER: &str = "Opened by the merge train. Do not push to this branch or press \"Update branch\": that cancels its CI and the train rebuilds.";

/// One bullet per member, then the warning against touching the branch.
/// Each member is a PR number and its title. Titles are one line already:
/// the candidate filter flattens whitespace.
pub fn train_body(members: &[(u64, &str)]) -> String {
    let mut body = String::new();
    for (number, title) in members {
        body.push_str(&format!("- #{number}: {title}\n"));
    }
    body.push('\n');
    body.push_str(TRAIN_BODY_FOOTER);
    body.push('\n');
    body
}

/// The clashing files for the conflict comment, as " in: `a`, `b`"; nothing
/// when git could not name them.
pub fn file_list(files: &[String]) -> String {
    if files.is_empty() {
        return String::new();
    }
    let quoted: Vec<String> = files.iter().map(|file| format!("`{file}`")).collect();
    format!(" in: {}", quoted.join(", "))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hash_list_joins_with_commas() {
        assert_eq!(hash_list(&[1, 22, 333]), "#1, #22, #333");
    }

    #[test]
    fn hash_list_of_one_has_no_separator() {
        assert_eq!(hash_list(&[7]), "#7");
    }

    #[test]
    fn hash_list_of_none_is_empty() {
        assert_eq!(hash_list(&[]), "");
    }

    #[test]
    fn space_hash_list_joins_with_spaces() {
        assert_eq!(space_hash_list(&[1, 2]), "#1 #2");
    }

    #[test]
    fn title_names_every_member() {
        assert_eq!(train_title(&[4, 9]), "Merge train: #4, #9");
    }

    #[test]
    fn body_lists_members_then_the_warning() {
        let body = train_body(&[(4, "fix a"), (9, "feat b")]);
        assert_eq!(
            body,
            "- #4: fix a\n- #9: feat b\n\nOpened by the merge train. Do not push to this branch or press \"Update branch\": that cancels its CI and the train rebuilds.\n"
        );
    }

    #[test]
    fn body_warns_against_updating_the_branch() {
        assert!(train_body(&[]).contains("Do not push to this branch or press \"Update branch\""));
    }

    #[test]
    fn the_file_list_quotes_each_file() {
        assert_eq!(file_list(&["a".into(), "b c".into()]), " in: `a`, `b c`");
        assert_eq!(file_list(&[]), "");
    }
}
