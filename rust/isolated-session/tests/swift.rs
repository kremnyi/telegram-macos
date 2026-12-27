#![forbid(unsafe_code)]
mod common;

#[test]
fn isolated_session() {
    for line in include_str!("swift.txt").lines() {
        let (seed, expected) = line.split_once(' ').unwrap();
        assert_eq!(common::answer(seed.parse().unwrap()), expected, "seed {seed}");
    }
}
