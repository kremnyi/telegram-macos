#![forbid(unsafe_code)]

use telegram_isolated_frame::{Frame, Header, Kind};
use telegram_isolated_session::{
    Attachments, Effect, Error, Limits, Message, MessageLimits, Operation, Priority, Refusal, Session,
};

fn start(concurrency: usize, waiting: usize) -> Session {
    Session::new(Limits::default(), concurrency, waiting, None).unwrap()
}

fn submit(session: &mut Session, priority: Priority, lane: Option<u32>) -> u64 {
    let op = Operation { id: 1, maximum_reply_bytes: 8, time_limit: 2.0, lane, reports_progress: true };
    session.submit(op, Message::default(), 8.0, priority, 0.0).unwrap()
}

fn receive(session: &mut Session, kind: Kind, id: u64, attachments: Option<Attachments>) {
    let h = Header {
        kind,
        generation: session.generation(),
        request_id: id,
        operation: u32::from(id != 0),
        detail: 0,
        payload_bytes: 0,
    };
    let frame = Frame::<()>::new(h, if kind == Kind::Message { vec![42] } else { vec![] });
    session.receive(Message { data: frame.encoded().unwrap(), attachments }, h.generation, 0.0);
}

fn ready(session: &mut Session) {
    receive(session, Kind::Ready, 0, None);
    assert!(session.next_candidate(session.generation(), 0.0).is_none());
}

fn requests(session: &mut Session) -> Vec<u64> {
    session
        .take_effects()
        .into_iter()
        .filter_map(|e| match e {
            Effect::Send(h, _) if h.kind == Kind::Request => Some(h.request_id),
            _ => None,
        })
        .collect()
}

#[test]
fn waiting_requests_get_one_more_try() {
    let mut a = start(1, 1);
    let first = submit(&mut a, Priority::User, None);
    let second = submit(&mut a, Priority::User, None);
    ready(&mut a);
    assert_eq!(requests(&mut a), [1, 2]);
    a.disconnect(1, &[1], 0.0);
    assert_eq!(a.usage(), (1, 0));
    assert!(
        matches!(a.take_effects().as_slice(),[Effect::Complete(id,Err(Error::Crashed)),Effect::Terminate(1),Effect::Launch(2),Effect::Send(..)] if *id==first)
    );
    let third = submit(&mut a, Priority::Background, None);
    ready(&mut a);
    assert_eq!(requests(&mut a), [3]);
    a.disconnect(2, &[], 0.0);
    assert_eq!(a.take_effects(), [Effect::Complete(second, Err(Error::ConnectionLost)), Effect::Terminate(2)]);
    assert_eq!(a.next_wake(), Some(0.25));
    a.tick(0.25);
    assert_eq!(a.generation(), 3);
    a.invalidate();
    assert!(a.take_effects().contains(&Effect::Complete(third, Err(Error::Unavailable))));
}

#[test]
fn a_draining_request_holds_its_lane_until_it_answers() {
    let mut a = start(2, 0);
    let first = submit(&mut a, Priority::User, Some(3));
    submit(&mut a, Priority::User, Some(3));
    submit(&mut a, Priority::User, Some(4));
    ready(&mut a);
    assert_eq!(requests(&mut a), [1, 2]);
    a.cancel(first, false, 0.0);
    assert!(
        matches!(a.take_effects().as_slice(),[Effect::Complete(1,Err(Error::Cancelled)),Effect::Send(h,_)] if h.kind==Kind::Cancel)
    );
    assert_eq!(a.next_wake(), Some(2.0));
    receive(&mut a, Kind::Reply, 1, None);
    assert!(a.next_candidate(1, 0.0).is_none());
    assert_eq!(requests(&mut a), [3]);
}

#[test]
fn cancellation_during_validation_does_not_complete_twice() {
    let mut a = start(1, 0);
    let first = submit(&mut a, Priority::User, None);
    ready(&mut a);
    a.take_effects();
    receive(&mut a, Kind::Reply, 1, None);
    let candidate = a.next_candidate(1, 0.0).unwrap();
    a.cancel(first, false, 0.0);
    a.settle(candidate, true, 0.1);
    assert!(matches!(a.take_effects().as_slice(), [Effect::Complete(1, Err(Error::Cancelled)), Effect::Send(..)]));
    assert_eq!(a.next_wake(), Some(90.1));
}

#[test]
fn messages_and_leases_end_with_the_connection() {
    let mut a = Session::new(Limits::default(), 1, 0, Some(MessageLimits { maximum_bytes: 8, surfaces: 1 })).unwrap();
    let lease = a.lease(0.0).unwrap();
    a.post(Message { data: vec![4], attachments: None }, lease, 0.0);
    ready(&mut a);
    let start = a.take_effects();
    assert!(start.iter().all(Effect::is_for_connection));
    assert!(matches!(start.last(),Some(Effect::Send(h,_)) if h.kind==Kind::Message));
    let attachments = Some(Attachments { handle: 71, files: 0, surfaces: 1 });
    receive(&mut a, Kind::Message, 0, attachments);
    assert!(a.next_candidate(1, 0.0).is_none());
    a.refuse_message(0.1);
    assert_eq!(
        a.take_effects(),
        [Effect::Message(Message { data: vec![42], attachments }), Effect::Lost(lease), Effect::Terminate(1)]
    );
}

#[test]
fn admission_and_refusals() {
    assert!(matches!(Session::new(Limits::default(), 16, 1, None), Err(Refusal::InvalidLimits)));
    let limits = Limits { maximum_requests: 4, ..Default::default() };
    let mut a = Session::new(limits, 1, 0, None).unwrap();
    for _ in 0..4 {
        submit(&mut a, Priority::Background, None);
    }
    submit(&mut a, Priority::User, None);
    let last = a.refuse(Error::UnsupportedOperation).unwrap();
    assert_eq!(a.usage(), (4, 0));
    let effects = a.take_effects();
    assert!(effects.contains(&Effect::Complete(4, Err(Error::Overloaded))));
    assert!(effects.contains(&Effect::Complete(last, Err(Error::UnsupportedOperation))));
}
