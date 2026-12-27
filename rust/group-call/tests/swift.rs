mod common;
use telegram_group_call::speakers::{Level, Speaker, Speakers, TimestampOverflow};

#[test]
fn recorded_swift_answers() {
    let mut count = 0;
    for line in include_str!("swift.txt").lines() {
        let (case, expected) = line.split_once(" => ").unwrap();
        assert_eq!(common::answer(case), expected, "{case}");
        count += 1;
    }
    assert_eq!(count, 400);
}

#[test]
fn overflow_keeps_the_last_frame_until_a_new_voice_replaces_it() {
    let mut speakers = Speakers::default();
    let mut level = Level { peer: 1, source: 2, level: 0.9, voice: true };
    speakers.update(&[level], i32::MIN).unwrap();
    assert_eq!(speakers.update(&[], i32::MAX), Err(TimestampOverflow));
    assert_eq!(speakers.active[&1], Speaker { source: 2, timestamp: i32::MIN });
    level.source = 3;
    speakers.update(&[level], i32::MAX).unwrap();
    assert_eq!(speakers.active[&1].source, 3);
}

#[test]
fn the_timeout_counts_from_the_last_voice() {
    let mut speakers = Speakers::default();
    let voice = Level { peer: 1, source: 2, level: 0.9, voice: true };
    let quiet = Level { level: 0.1, ..voice };
    speakers.update(&[voice, Level { peer: 2, ..voice }], 0).unwrap();
    speakers.update(&[quiet], 1).unwrap();
    assert_eq!(speakers.active.len(), 2);
    speakers.update(&[quiet], 2).unwrap();
    assert_eq!(speakers.active.keys().copied().collect::<Vec<_>>(), [2]);
    speakers.update(&[], 3).unwrap();
    assert!(speakers.active.is_empty());
}
