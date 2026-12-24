#![forbid(unsafe_code)]
#![doc = include_str!("../README.md")]

use vstd::prelude::*;

verus! {

/// Returns the larger of `a` and `b`.
///
/// Verus proves the `ensures` clauses for every input (`scripts/verus.sh`).
pub fn max(a: u64, b: u64) -> (result: u64)
    ensures
        result >= a,
        result >= b,
        result == a || result == b,
{
    if a >= b {
        a
    } else {
        b
    }
}

} // verus!

#[cfg(test)]
mod tests {
    use super::max;

    #[test]
    fn crate_metadata_is_available() {
        assert_eq!(env!("CARGO_PKG_NAME"), "{{project_name}}");
    }

    #[test]
    fn max_returns_the_larger_argument() {
        assert_eq!(max(1, 2), 2);
        assert_eq!(max(2, 1), 2);
        assert_eq!(max(3, 3), 3);
    }
}
