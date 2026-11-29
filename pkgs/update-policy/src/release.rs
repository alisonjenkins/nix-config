//! Release branches in flake input refs: `nixos-26.05` and its siblings.

/// The root input whose release every other release-named input must match.
pub const MAIN_INPUT: &str = "nixpkgs";

const PREFIXES: [&str; 4] = ["nixos-", "nixpkgs-", "release-", "nix-darwin-"];
const SUFFIXES: [&str; 2] = ["-darwin", "-small"];

/// `YY.MM`: two digits, a dot, two digits.
pub fn is_release(s: &str) -> bool {
    let b = s.as_bytes();
    b.len() == 5 && b[2] == b'.' && [b[0], b[1], b[3], b[4]].iter().all(u8::is_ascii_digit)
}

/// The release a ref names (`nixos-26.05`, `nixos-26.05-small`,
/// `nixpkgs-26.05-darwin`, `release-26.05`, `nix-darwin-26.05` all give
/// `26.05`), or `None` for a ref that follows no release, such as `master`,
/// `nixos-unstable` or a tag.
pub fn release_of(reference: &str) -> Option<&str> {
    let rest = PREFIXES.iter().find_map(|p| reference.strip_prefix(p))?;
    let version = SUFFIXES
        .iter()
        .find_map(|s| rest.strip_suffix(s))
        .unwrap_or(rest);
    is_release(version).then_some(version)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn release_refs() {
        for (reference, want) in [
            ("nixos-26.05", Some("26.05")),
            ("nixos-26.05-small", Some("26.05")),
            ("nixpkgs-25.11-darwin", Some("25.11")),
            ("release-26.05", Some("26.05")),
            ("nix-darwin-26.05", Some("26.05")),
            ("nixos-unstable", None),
            ("nixpkgs-unstable", None),
            ("nixos-unstable-small", None),
            ("master", None),
            ("main", None),
            ("v1.7.0", None),
            ("gnome-49", None),
            ("future-26.11", None),
            ("26.05", None),
            ("nixos-26.05-beta", None),
            ("release-26.5", None),
            ("release-26.055", None),
            ("", None),
        ] {
            assert_eq!(release_of(reference), want, "{reference}");
        }
    }

    #[test]
    fn release_shape() {
        assert!(is_release("24.11"));
        for bad in [
            "2411", "24-11", "a4.11", "2a.11", "24.a1", "24.1a", "24.1", "24.111", "",
        ] {
            assert!(!is_release(bad), "{bad}");
        }
    }
}
