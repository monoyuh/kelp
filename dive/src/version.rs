//! Version ordering.
//!
//! Package versions follow the usual upstream style (`6.18.71`, `1.38.0`,
//! `1.0.0-2`, `2.44+git1`). Ordering uses the well-known dpkg algorithm:
//! alternating non-digit and digit runs, digit runs compared numerically and
//! `~` sorting before everything (so `1.0~rc1 < 1.0`). It handles the
//! real-world cases plain string equality gets wrong (`1.10 > 1.9`,
//! `1.0-2 > 1.0-1`) without imposing semver's stricter rules on upstream
//! version strings.

use std::cmp::Ordering;

fn order(byte: Option<u8>) -> i32 {
    match byte {
        None => 0,
        Some(b'~') => -1,
        Some(c) if c.is_ascii_digit() => 0,
        Some(c) if c.is_ascii_alphabetic() => c as i32,
        Some(c) => c as i32 + 256,
    }
}

fn verrevcmp(a: &[u8], b: &[u8]) -> Ordering {
    let (mut i, mut j) = (0usize, 0usize);
    while i < a.len() || j < b.len() {
        // Compare the non-digit prefixes byte by byte.
        while (i < a.len() && !a[i].is_ascii_digit())
            || (j < b.len() && !b[j].is_ascii_digit())
        {
            let ac = order(a.get(i).copied());
            let bc = order(b.get(j).copied());
            if ac != bc {
                return if ac < bc {
                    Ordering::Less
                } else {
                    Ordering::Greater
                };
            }
            i += 1;
            j += 1;
        }
        // Skip leading zeroes, then compare the digit runs as integers.
        while i < a.len() && a[i] == b'0' {
            i += 1;
        }
        while j < b.len() && b[j] == b'0' {
            j += 1;
        }
        let mut first_diff = Ordering::Equal;
        while i < a.len() && a[i].is_ascii_digit() && j < b.len() && b[j].is_ascii_digit() {
            if first_diff == Ordering::Equal {
                first_diff = a[i].cmp(&b[j]);
            }
            i += 1;
            j += 1;
        }
        if i < a.len() && a[i].is_ascii_digit() {
            return Ordering::Greater;
        }
        if j < b.len() && b[j].is_ascii_digit() {
            return Ordering::Less;
        }
        if first_diff != Ordering::Equal {
            return first_diff;
        }
    }
    Ordering::Equal
}

/// Compare two package versions.
pub fn compare(a: &str, b: &str) -> Ordering {
    // An optional numeric epoch prefix (`2:1.0`) outranks the rest of the
    // version, as in Debian. With no colon both epochs are zero.
    fn split_epoch(s: &str) -> (u64, &str) {
        match s.split_once(':') {
            Some((epoch, rest)) if !epoch.is_empty() && epoch.bytes().all(|c| c.is_ascii_digit()) => {
                (epoch.parse().unwrap_or(u64::MAX), rest)
            }
            _ => (0, s),
        }
    }
    let (ea, ra) = split_epoch(a);
    let (eb, rb) = split_epoch(b);
    ea.cmp(&eb).then_with(|| verrevcmp(ra.as_bytes(), rb.as_bytes()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cmp::Ordering::*;

    #[test]
    fn numeric_components_are_not_lexical() {
        assert_eq!(compare("1.9", "1.10"), Less);
        assert_eq!(compare("1.10", "1.9"), Greater);
        assert_eq!(compare("6.18.71", "6.18.9"), Greater);
        assert_eq!(compare("1.0-10", "1.0-2"), Greater);
        assert_eq!(compare("1.01", "1.1"), Equal);
    }

    #[test]
    fn longer_version_wins_unless_tilde_marks_prerelease() {
        assert_eq!(compare("1.0", "1.0.1"), Less);
        assert_eq!(compare("1.0.1", "1.0"), Greater);
        assert_eq!(compare("1.0~rc1", "1.0"), Less);
        assert_eq!(compare("1.0~rc1", "1.0~rc2"), Less);
        assert_eq!(compare("1.0+b1", "1.0"), Greater);
        assert_eq!(compare("1.0-1", "1.0"), Greater);
    }

    #[test]
    fn epochs_outrank_the_rest() {
        assert_eq!(compare("1:1.0", "2.0"), Greater);
        assert_eq!(compare("2:0.1", "1:9.9"), Greater);
        assert_eq!(compare("0:1.0", "1.0"), Equal);
    }

    #[test]
    fn equality_for_identical_and_empty_versions() {
        assert_eq!(compare("2.44", "2.44"), Equal);
        assert_eq!(compare("", ""), Equal);
        assert_eq!(compare("", "1"), Less);
    }
}
