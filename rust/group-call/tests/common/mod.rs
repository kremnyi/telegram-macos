use std::collections::{HashMap, HashSet};
use std::str::SplitWhitespace;
use telegram_group_call::{Mute, connection::*, speakers::*, state::*};

fn opt<T: ToString>(v: Option<T>) -> String {
    v.map_or_else(|| "-".into(), |v| v.to_string())
}

fn mute(v: Option<Mute>) -> i32 {
    v.map_or(-1, |m| i32::from(m.can_unmute) + 2 * i32::from(m.muted_by_you))
}

fn show(info: Info<'_>) -> String {
    let m = info.default_mute.unwrap();
    let d = info.details;
    format!(
        "{},{},{},{},{},{},{},{},{},{},{},{},{}",
        info.count,
        opt(info.stream_dc),
        opt(d.title),
        opt(d.schedule),
        d.subscribed as u8,
        opt(d.recording),
        info.ascending as u8,
        m.muted as u8,
        m.can_change as u8,
        opt(d.messages.unwrap().stars),
        info.video as u8,
        info.unmuted_video_limit,
        info.creator as u8
    )
}

fn read<T: std::str::FromStr>(input: &mut SplitWhitespace<'_>) -> T
where
    T::Err: std::fmt::Debug,
{
    input.next().unwrap().parse().unwrap()
}

fn sorted<K: Ord + Copy + std::hash::Hash, V>(map: &HashMap<K, V>, f: impl Fn(K, &V) -> String) -> String {
    let mut keys: Vec<_> = map.keys().copied().collect();
    keys.sort_unstable();
    keys.into_iter().map(|k| f(k, &map[&k])).collect::<Vec<_>>().join(",")
}

fn audio(input: &mut SplitWhitespace<'_>, timestamp: i32) -> String {
    let now = f64::from_bits(read(input));
    let mut speakers = Speakers::default();
    let mut history = HashMap::new();
    let mut out = vec![];
    for (time, report_at) in [(0, 0.0), (timestamp, now)] {
        let levels: Vec<_> = (0..read::<usize>(input))
            .map(|_| Level {
                peer: read(input),
                source: read(input),
                level: f32::from_bits(read(input)),
                voice: read::<u8>(input) == 1,
            })
            .collect();
        let audible = speakers.update(&levels, time).unwrap();
        let report = speakers.report(&mut history, report_at);
        out.push(
            audible
                .iter()
                .map(|&i| {
                    let l = levels[i];
                    format!("{}:{}:{}:{}", l.peer, l.source, l.level.to_bits(), l.voice as u8)
                })
                .collect::<Vec<_>>()
                .join(","),
        );
        out.push(sorted(&speakers.active, |k, v| format!("{k}:{}:{}", v.source, v.timestamp)));
        out.push(sorted(&report, |k, v| format!("{k}:{v}")));
        out.push(sorted(&history, |k, v| format!("{k}:{}", v.to_bits())));
    }
    out.join("|")
}

fn sources(input: &mut SplitWhitespace<'_>, ascending: bool) -> String {
    let mut people = Vec::new();
    let mut ids = Vec::new();
    let mut members = Vec::new();
    for _ in 0..read::<usize>(input) {
        let id: i64 = read(input);
        let peer = (id != -1).then_some(Peer { id, raw_id: id & 255 });
        ids.push(peer.map(|p| p.id));
        people.push(Sources {
            peer,
            microphone: input.next().unwrap().parse().ok(),
            presentation: input.next().unwrap().parse().ok(),
        });
        members.push((id, [Role::Member, Role::Creator, Role::Admin][read::<usize>(input)]));
    }
    let mut mapping = HashMap::new();
    record(&mut mapping, &people);
    let names = users(&HashSet::from([0, 1, 3, u32::MAX]), &people);
    let admins = admin_ids(&members).into_iter().map(|n| n.to_string()).collect::<Vec<_>>().join(",");
    let joined = |row| match row {
        Row::Stream => 0,
        Row::Participant(i) => i + 1,
    };
    let (stream, rows) = append_stream(&ids, 1, 0, |a, b, _| {
        let order = joined(a).cmp(&joined(b));
        if ascending { order } else { order.reverse() }
    });
    let rows = rows.into_iter().map(|r| joined(r).to_string()).collect::<Vec<_>>().join(",");
    let owners = sorted(&mapping, |k, v| format!("{k}:{}:{}", v.peer, v.presentation as u8));
    let names = sorted(&names, |k, v| format!("{k}:{v}"));
    format!("{owners}|{names}|{admins}|{rows}|{}:{}:{}", stream.source, stream.endpoint, mute(Some(stream.mute)))
}

pub fn answer(line: &str) -> String {
    let mut input = line.split_whitespace();
    let kind = input.next().unwrap();
    let flags: i32 = read(&mut input);
    let b = |n: u32| flags & (1 << n) != 0;
    match kind {
        "A" => audio(&mut input, flags),
        "B" => sources(&mut input, b(0)),
        "C" => {
            let mode = [Mode::Rtc, Mode::Broadcast { external: false }, Mode::Broadcast { external: true }]
                [(flags as usize >> 4) % 3];
            let j = join(mode, b(6)) as u8;
            let phases = [Phase::Requesting, Phase::Scheduled, Phase::Active, Phase::Established];
            let t = transition(phases[flags as usize & 3], phases[(flags as usize >> 2) & 3]);
            let after = match t.after {
                After::None => "none",
                After::Established => "established",
                After::ScheduledActive => "scheduledActive",
            };
            let (net, check) = network(b(7), b(8).then(|| b(9)));
            let check = match check {
                Check::None => "none",
                Check::Start => "start",
                Check::Stop => "stop",
            };
            let code = [JoinError::Other, JoinError::AnonymousNotAllowed, JoinError::TooManyParticipants]
                [(flags as usize >> 10) % 3]
                .code();
            let leave = call_to_leave(
                b(12).then_some(Call { id: 5, access_hash: 6 }),
                b(13).then_some(Call { id: 7, access_hash: 8 }),
            );
            let v = volume(input.next().unwrap().parse().ok(), b(14).then(|| b(15)));
            let m = self_mute(b(16).then(|| Mute { can_unmute: b(17), muted_by_you: b(18) }), b(19), b(20));
            format!(
                "{j} {} {} {after} {} {} {check} {} {} {} {} {}",
                t.wants_join as u8,
                t.reset_connecting as u8,
                (net == Network::Connected) as u8,
                (net == Network::Connecting) as u8,
                opt(code),
                opt(leave.map(|c| c.id)),
                opt(leave.map(|c| c.access_hash)),
                opt(v.map(f64::to_bits)),
                mute(m)
            )
        }
        "D" => {
            let messages = Messages { enabled: b(0), can_change: b(1), stars: b(2).then_some(7) };
            let kind = Kind { stream: b(4), channel: b(5), conference: b(6) };
            let mut v = Presentation::initial(2, kind, b(7), Some("old"), Some(50), b(3), Some(messages));
            let initial = format!("{} {} {}", mute(v.mute), (v.network == Network::Connecting) as u8, opt(v.stars));
            let state = Participants {
                admins: if b(8) { &[1] } else { &[] },
                creator: b(9),
                default_mute: DefaultMute { muted: b(10), can_change: b(11) },
                messages,
                default_send_as: b(12).then_some(3),
                recording: b(13).then_some(60),
                title: b(14).then(|| input.next().unwrap()),
                schedule: b(15).then_some(70),
                subscribed: b(16),
                total: 9,
                ascending: b(17),
                video: b(18),
                unmuted_video_limit: 30,
            };
            v.admins = &[2];
            v.default_muted = b(19).then_some(true);
            v.apply(&state, if b(20) { Some(if b(21) { &[1] } else { &[] }) } else { None }, 1, b(22));
            let mut summary = Info {
                details: Details {
                    title: Some("old"),
                    schedule: Some(50),
                    subscribed: true,
                    recording: Some(40),
                    messages: None,
                },
                count: 1,
                stream_dc: Some(4),
                ascending: false,
                default_mute: b(23).then_some(DefaultMute { muted: false, can_change: true }),
                video: false,
                unmuted_video_limit: 0,
                creator: true,
            };
            let mut started = summary.clone();
            summary.summary(&state);
            started.started(&state);
            let d = v.details;
            let default = opt(v.default_muted.map(|m| if m { "muted" } else { "unmuted" }));
            format!(
                "{initial} {} {} {default} {} {} {} {} {} {} {} {} {} {} {}",
                v.can_manage as u8,
                v.admins.first().unwrap_or(&0),
                opt(d.title),
                opt(d.schedule),
                d.subscribed as u8,
                opt(d.recording),
                opt(v.default_send_as),
                opt(v.stars),
                v.kind.stream as u8,
                v.kind.channel as u8,
                v.kind.conference as u8,
                show(summary),
                show(started)
            )
        }
        _ => unreachable!(),
    }
}
