#![forbid(unsafe_code)]
use telegram_video_message::{Effect, Effect::*, Event, Event::*, Machine, Phase, Take};

fn run(m: &mut Machine, events: impl IntoIterator<Item = Event<'static>>) -> Vec<Effect> {
    events.into_iter().fold(Vec::new(), |_, e| m.handle(e))
}

fn recording(seconds: f64) -> Machine {
    let mut m = Machine::new("a");
    run(&mut m, [Start, Ready, Prepared, Elapsed(seconds)]);
    m
}

fn take(path: &str, seconds: f64) -> Take {
    Take { path: path.into(), seconds }
}

fn joined(id: i64, path: &str, seconds: f64) -> Event<'static> {
    Joined(id, Some(take(path, seconds)))
}

fn join(id: i64, paths: &[&str], path: &str) -> Effect {
    Join { id, paths: paths.iter().map(|&p| p.into()).collect(), range: None, path: path.into() }
}

fn lost(seconds: Option<f64>, sent: bool) -> Effect {
    NotStored { seconds, sent }
}

fn publish(phase: Phase) -> Effect {
    Publish(phase)
}

#[test]
fn a_recording_is_sent_as_its_original_file() {
    let mut m = Machine::new("a");
    assert_eq!(m.handle(Start), [publish(Phase::Starting), OpenCapture]);
    assert_eq!(m.handle(Start), []);
    assert_eq!(m.handle(Ready), [publish(Phase::Recording), Begin("a".into())]);
    assert_eq!(run(&mut m, [Prepared, Elapsed(1.5)]), []);
    assert_eq!(m.handle(Stop), [publish(Phase::Stopping), End]);
    assert_eq!(m.handle(Ended(1.6)), [publish(Phase::Finished), CloseCapture]);
    assert_eq!(m.result(), Some(&take("a", 1.6)));
    assert!(m.original_take());
}

#[test]
fn pause_and_resume_join_every_segment() {
    let mut m = recording(3.);
    assert_eq!(m.handle(Pause), [End]);
    assert_eq!(m.handle(Resume("b")), []);
    assert_eq!(m.handle(Ended(3.)), [publish(Phase::Paused)]);
    assert_eq!(m.handle(Resume("b")), [AbandonJoin, publish(Phase::Recording), Begin("b".into())]);
    assert!(!m.original_take());
    run(&mut m, [Prepared, Elapsed(2.)]);
    assert_eq!(m.total(), 5.);
    assert_eq!(run(&mut m, [Pause, Ended(2.)]), [join(1, &["a", "b"], "a.joined0.mp4")]);
    assert_eq!(m.handle(joined(1, "j", 5.)), [publish(Phase::Paused)]);
    assert_eq!(m.handle(Stop), [publish(Phase::Stopping), AbandonJoin, publish(Phase::Finished), CloseCapture]);
    assert_eq!(m.result().map(|t| t.seconds), Some(5.));
}

#[test]
fn resume_after_a_join_removes_only_the_joined_file() {
    let mut m = recording(3.);
    run(
        &mut m,
        [Pause, Ended(3.), Resume("b"), Prepared, Elapsed(1.), Pause, Ended(1.), joined(1, "a.joined0.mp4", 4.)],
    );
    assert_eq!(
        m.handle(Resume("c")),
        [AbandonJoin, Remove(vec!["a.joined0.mp4".into()]), publish(Phase::Recording), Begin("c".into())]
    );
    assert_eq!(m.files(), ["a", "b", "c"]);
}

#[test]
fn stop_while_a_pause_is_pending_keeps_the_last_segment() {
    let mut m = recording(3.);
    m.handle(Pause);
    assert_eq!(m.handle(Stop), [publish(Phase::Stopping)]);
    assert_eq!(m.handle(Ended(3.)), [publish(Phase::Finished), CloseCapture]);
}

#[test]
fn pauses_and_stops_wait_for_the_writer() {
    let mut first = Machine::new("a");
    run(&mut first, [Start, Ready]);
    assert_eq!(first.handle(Pause), []);
    assert_eq!(first.phase(), Phase::Recording);
    for (stops, last) in [(false, publish(Phase::Paused)), (true, CloseCapture)] {
        let mut m = recording(3.);
        run(&mut m, [Pause, Ended(3.), Resume("b")]);
        assert!(!m.handle(if stops { Stop } else { Pause }).contains(&End));
        assert_eq!(m.handle(Prepared), [End]);
        assert_eq!(m.handle(Ended(0.)).last(), Some(&last));
        assert_eq!(m.result(), Some(&take("a", 3.)));
    }
}

#[test]
fn the_limit_pauses_the_recording_once() {
    let mut m = recording(59.9);
    assert_eq!(m.handle(Elapsed(60.)), [End]);
    assert_eq!(m.handle(Elapsed(60.1)), []);
    assert_eq!(m.handle(Ended(60.)), [publish(Phase::Paused)]);
    assert_eq!(m.handle(Resume("b")), []);
    assert!(m.handle(Stop).ends_with(&[publish(Phase::Finished), CloseCapture]));
    assert_eq!(m.result().map(|t| t.seconds), Some(60.));
}

#[test]
fn the_limit_counts_every_segment() {
    let mut m = recording(40.);
    run(&mut m, [Pause, Ended(40.), Resume("b"), Prepared]);
    assert_eq!(m.handle(Elapsed(19.)), []);
    assert_eq!(m.handle(Elapsed(20.)), [End]);
}

#[test]
fn cancel_releases_the_capture_in_every_phase() {
    let phases: [fn() -> Vec<Event<'static>>; 7] = [
        || vec![],
        || vec![Start],
        || vec![Start, Ready],
        || vec![Start, Ready, Prepared, Elapsed(2.)],
        || vec![Start, Ready, Prepared, Elapsed(2.), Pause],
        || vec![Start, Ready, Prepared, Elapsed(2.), Pause, Ended(2.)],
        || vec![Start, Ready, Prepared, Elapsed(2.), Stop],
    ];
    for events in phases {
        let mut m = Machine::new("a");
        run(&mut m, events());
        assert_eq!(m.handle(Cancel), [publish(Phase::Stopped), AbandonJoin, CloseCapture]);
        assert_eq!(run(&mut m, [Ready, Prepared, Ended(2.)]), []);
        assert_eq!(m.phase(), Phase::Stopped);
        assert!(m.result().is_none());
    }
}

#[test]
fn a_recording_under_half_a_second_is_dropped() {
    let mut m = recording(0.4);
    assert_eq!(m.handle(Stop), [publish(Phase::Stopping), publish(Phase::Stopped), AbandonJoin, CloseCapture]);
    let mut late = recording(0.6);
    late.handle(Stop);
    assert_eq!(late.handle(Ended(0.3)).first(), Some(&publish(Phase::Stopped)));
}

#[test]
fn a_refused_permission_fails_the_start() {
    let mut m = Machine::new("a");
    m.handle(Start);
    assert_eq!(m.handle(Failure), [publish(Phase::Failed), AbandonJoin, CloseCapture]);
    assert_eq!(run(&mut m, [Ready, Stop, Cancel]), []);
}

#[test]
fn an_unplugged_camera_keeps_what_was_recorded() {
    let mut m = recording(3.);
    assert_eq!(m.handle(DeviceLost), [End]);
    assert_eq!(m.handle(Ended(3.)), [publish(Phase::Paused), CloseCapture]);
    assert_eq!(m.handle(Resume("b")), []);
    assert!(m.handle(Stop).ends_with(&[publish(Phase::Finished), CloseCapture]));
    let mut starting = Machine::new("a");
    starting.handle(Start);
    assert_eq!(starting.handle(DeviceLost).first(), Some(&publish(Phase::Failed)));
}

fn resumed() -> Machine {
    let mut m = Machine::new("a");
    run(&mut m, [Restore(vec![take("a", 3.)]), Resume("b")]);
    m
}

#[test]
fn an_interrupted_restart_keeps_the_restored_take() {
    for event in 0..4 {
        let mut m = resumed();
        let (effects, expected) = match event {
            0 => (m.handle(Pause), vec![publish(Phase::Paused)]),
            1 => (m.handle(DeviceLost), vec![publish(Phase::Paused), CloseCapture]),
            2 => (m.handle(Failure), vec![publish(Phase::Paused), CloseCapture]),
            _ => (m.handle(Stop), vec![publish(Phase::Stopping), publish(Phase::Finished), CloseCapture]),
        };
        assert_eq!(effects, expected, "{event}");
        assert_eq!(m.result(), Some(&take("a", 3.)));
        if event == 0 {
            assert_eq!(run(&mut m, [Resume("b"), Pause]), [publish(Phase::Paused)]);
        }
        assert_eq!(m.handle(Ready), []);
        let again = m.handle(Resume("b"));
        if event == 0 {
            assert_eq!(again, [AbandonJoin, publish(Phase::Recording), Begin("b".into())]);
        } else {
            assert_eq!(again, []);
        }
    }
}

#[test]
fn a_restored_recording_goes_on_and_is_sent_joined() {
    let mut m = resumed();
    assert_eq!(m.handle(Ready), [publish(Phase::Recording), Begin("b".into())]);
    assert_eq!(run(&mut m, [Prepared, Elapsed(2.), Pause, Ended(2.)]), [join(1, &["a", "b"], "a.joined0.mp4")]);
    assert_eq!((m.segments().len(), m.ending()), (2, false));
    let mut sent = resumed();
    run(&mut sent, [Ready, Prepared, Elapsed(2.), Stop]);
    assert!(sent.ending());
    assert_eq!(sent.handle(Ended(2.)), [join(1, &["a", "b"], "a.joined0.mp4")]);
    assert!(!sent.ending());
    for fails in [true, false] {
        let mut parts = Machine::new("a");
        assert_eq!(parts.handle(Restore(m.segments().to_vec())), [join(1, &["a", "b"], "a.joined0.mp4")]);
        assert_eq!(parts.handle(Start), []);
        assert_eq!(parts.phase(), Phase::Pausing);
        if fails {
            assert_eq!(parts.handle(Joined(1, None)).first(), Some(&publish(Phase::Failed)));
            assert!(parts.result().is_none());
        } else {
            assert_eq!(parts.handle(joined(1, "j", 5.)), [publish(Phase::Paused)]);
        }
    }
}

#[test]
fn a_write_error_fails_a_recording_with_no_finished_segment() {
    for event in 0..3 {
        let mut m = recording(3.);
        match event {
            1 => drop(m.handle(Stop)),
            2 => drop(m.handle(Pause)),
            _ => {}
        }
        assert_eq!(m.handle(Failure), [publish(Phase::Failed), AbandonJoin, CloseCapture, lost(None, false)]);
        assert_eq!(m.handle(Ended(3.)), []);
    }
    let mut m = recording(3.);
    run(&mut m, [Pause, Ended(3.), Resume("b"), Prepared, Elapsed(1.), Stop, Ended(1.)]);
    assert_eq!(m.handle(Joined(1, None)), [publish(Phase::Finished), CloseCapture, lost(Some(3.), true)]);
    assert_eq!(m.result(), Some(&take("a", 3.)));
}

#[test]
fn a_trim_replaces_the_recording() {
    let mut m = recording(3.);
    run(&mut m, [Pause, Ended(3.)]);
    for bad in [-1.0..2.0, 1.0..4.0, 1.0..1.0] {
        assert_eq!(m.handle(Trim(bad, "t")), []);
    }
    let cut = Join { id: 1, paths: vec!["a".into()], range: Some(1.0..2.0), path: "t".into() };
    assert_eq!(m.handle(Trim(1.0..2.0, "t")), [cut]);
    assert!(m.trimming());
    assert_eq!(m.handle(joined(7, "t", 1.)), []);
    assert_eq!(m.handle(joined(1, "t", 1.)), [publish(Phase::Paused)]);
    assert_eq!(m.completed(), 1.);
    assert!(!m.original_take());
    assert_eq!(m.handle(Trim(0.0..1.0, "u")).len(), 1);
    assert_eq!(m.handle(Joined(2, None)), []);
    assert_eq!(m.result().map(|t| t.path.as_str()), Some("t"));
}

fn after(segments: &[f64]) -> Machine {
    let mut m = Machine::new("0");
    run(&mut m, [Start, Ready, Prepared]);
    for (index, &seconds) in segments.iter().enumerate() {
        run(&mut m, [Elapsed(seconds), Pause, Ended(seconds)]);
        if index > 0 {
            let total = m.completed();
            m.handle(joined(index as i64, "joined", total));
        }
        m.handle(Resume(&(index + 1).to_string()));
        m.handle(Prepared);
    }
    m.handle(Elapsed(2.));
    m
}

#[test]
fn a_write_error_after_a_pause_keeps_the_finished_segment() {
    for pauses in [false, true] {
        let mut m = after(&[3.]);
        if pauses {
            m.handle(Pause);
        }
        assert_eq!(m.handle(Failure), [publish(Phase::Paused), CloseCapture, lost(Some(3.), false)]);
        assert_eq!(m.result(), Some(&take("0", 3.)));
        assert_eq!(m.total(), 3.);
        assert_eq!(run(&mut m, [Failure, Ended(2.), Resume("2")]), []);
        assert_eq!(m.handle(Stop), [publish(Phase::Stopping), AbandonJoin, publish(Phase::Finished), CloseCapture]);
        assert_eq!(m.result(), Some(&take("0", 3.)));
    }
}

#[test]
fn a_write_error_while_sending_sends_the_finished_segment_and_says_so() {
    let mut m = after(&[3.]);
    m.handle(Stop);
    assert_eq!(m.handle(Failure), [publish(Phase::Finished), CloseCapture, lost(Some(3.), true)]);
    assert_eq!(m.result(), Some(&take("0", 3.)));
}

#[test]
fn a_write_error_joins_every_finished_segment() {
    let failing = || {
        let mut m = after(&[3., 4.]);
        assert_eq!(m.handle(Failure), [join(2, &["0", "1"], "0.joined1.mp4")]);
        assert_eq!(m.phase(), Phase::Pausing);
        m
    };
    let mut m = failing();
    assert_eq!(m.handle(joined(2, "j", 7.)), [publish(Phase::Paused), CloseCapture, lost(Some(7.), false)]);
    assert_eq!(m.result(), Some(&take("j", 7.)));
    let mut stopped = failing();
    assert_eq!(
        run(&mut stopped, [Stop, joined(2, "j", 7.)]),
        [publish(Phase::Finished), CloseCapture, lost(Some(7.), true)]
    );
    let mut failed = failing();
    assert_eq!(failed.handle(Joined(2, None)), [publish(Phase::Paused), CloseCapture, lost(Some(4.), false)]);
    assert_eq!(failed.result(), Some(&take("1", 4.)));
}

#[test]
fn an_end_that_comes_after_the_error_is_ignored() {
    for stops in [false, true] {
        let mut m = after(&[3., 4.]);
        assert_eq!(m.handle(if stops { Stop } else { Pause }).last(), Some(&End));
        assert_eq!(m.handle(Failure), [join(2, &["0", "1"], "0.joined1.mp4")]);
        assert_eq!(m.handle(Ended(2.)), []);
        assert_eq!(m.total(), 7.);
        assert_eq!(m.handle(joined(2, "j", 7.)).last(), Some(&lost(Some(7.), stops)));
    }
}

#[test]
fn a_failed_join_keeps_the_longest_segment() {
    for (segments, kept) in [([3., 50.], 1), ([4., 3.], 0), ([3., 3.], 0), ([0.2, 4.], 1)] {
        let mut m = after(&segments);
        run(&mut m, [Pause, Ended(2.)]);
        let expected = take(&kept.to_string(), segments[kept]);
        assert_eq!(m.handle(Joined(2, None)), [publish(Phase::Paused), lost(Some(expected.seconds), false)]);
        assert_eq!(m.result(), Some(&expected));
        assert_eq!(m.total(), expected.seconds);
        assert_eq!(m.handle(Resume("next")), [AbandonJoin, publish(Phase::Recording), Begin("next".into())]);
    }
    let mut full = after(&[40.]);
    run(&mut full, [Elapsed(20.), Ended(20.), Joined(1, None)]);
    assert_eq!(full.handle(Resume("next")).last(), Some(&Begin("next".into())));
    let mut short = after(&[0.3]);
    assert_eq!(
        run(&mut short, [Pause, Ended(0.3), Joined(1, None)]),
        [publish(Phase::Failed), AbandonJoin, CloseCapture, lost(None, false)]
    );
}

#[test]
fn a_recording_with_nothing_to_send_is_lost_aloud() {
    for (segments, event) in [(&[][..], 0), (&[], 1), (&[], 2), (&[0.3], 0), (&[0.3], 1)] {
        let mut m = after(segments);
        match event {
            1 => drop(m.handle(Stop)),
            2 => drop(m.handle(Pause)),
            _ => {}
        }
        assert_eq!(m.handle(Failure), [publish(Phase::Failed), AbandonJoin, CloseCapture, lost(None, false)]);
        assert!(m.result().is_none());
    }
}

#[test]
fn an_error_without_an_open_file_loses_nothing() {
    let paused = || {
        let mut m = after(&[3.]);
        run(&mut m, [Pause, Ended(2.)]);
        m
    };
    let mut m = paused();
    m.handle(joined(1, "j", 5.));
    assert_eq!(m.handle(Failure), [CloseCapture]);
    assert_eq!(m.result(), Some(&take("j", 5.)));
    let mut joining = paused();
    assert_eq!(joining.handle(Failure), []);
    assert_eq!(joining.handle(joined(1, "j", 5.)), [publish(Phase::Paused), CloseCapture]);
}
