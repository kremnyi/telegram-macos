use crate::{Mute, PeerId, connection::Network};
use std::cmp::Ordering;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Messages {
    pub enabled: bool,
    pub can_change: bool,
    pub stars: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DefaultMute {
    pub muted: bool,
    pub can_change: bool,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Details<'a> {
    pub title: Option<&'a str>,
    pub schedule: Option<i32>,
    pub subscribed: bool,
    pub recording: Option<i32>,
    pub messages: Option<Messages>,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Kind {
    pub stream: bool,
    pub channel: bool,
    pub conference: bool,
}

#[derive(Debug)]
pub struct Participants<'a> {
    pub admins: &'a [PeerId],
    pub creator: bool,
    pub default_mute: DefaultMute,
    pub messages: Messages,
    pub default_send_as: Option<PeerId>,
    pub recording: Option<i32>,
    pub title: Option<&'a str>,
    pub schedule: Option<i32>,
    pub subscribed: bool,
    pub total: i64,
    pub ascending: bool,
    pub video: bool,
    pub unmuted_video_limit: i64,
}

impl<'a> Participants<'a> {
    fn details(&self) -> Details<'a> {
        Details {
            title: self.title,
            schedule: self.schedule,
            subscribed: self.subscribed,
            recording: self.recording,
            messages: Some(self.messages),
        }
    }
}

#[derive(Debug)]
pub struct Presentation<'a> {
    pub me: PeerId,
    pub kind: Kind,
    pub network: Network,
    pub can_manage: bool,
    pub admins: &'a [PeerId],
    pub mute: Option<Mute>,
    pub default_muted: Option<bool>,
    pub details: Details<'a>,
    pub raised_hand: bool,
    pub video: bool,
    pub default_send_as: Option<PeerId>,
    pub stars: Option<i64>,
}

impl<'a> Presentation<'a> {
    pub fn initial(
        me: PeerId,
        kind: Kind,
        muted: bool,
        title: Option<&'a str>,
        schedule: Option<i32>,
        subscribed: bool,
        messages: Option<Messages>,
    ) -> Self {
        Self {
            me,
            kind,
            network: Network::Connecting,
            can_manage: false,
            admins: &[],
            mute: muted.then_some(Mute { can_unmute: true, muted_by_you: false }),
            default_muted: None,
            details: Details { title, schedule, subscribed, recording: None, messages },
            raised_hand: false,
            video: false,
            default_send_as: None,
            stars: None,
        }
    }

    pub fn apply(
        &mut self,
        state: &Participants<'a>,
        admins: Option<&'a [PeerId]>,
        account: PeerId,
        update_subscription: bool,
    ) {
        if let Some(ids) = admins {
            self.admins = ids;
        }
        self.can_manage = state.creator || admins.unwrap_or(state.admins).contains(&account);
        if self.can_manage && state.default_mute.can_change {
            self.default_muted = Some(state.default_mute.muted);
        }
        let subscribed = if update_subscription { state.subscribed } else { self.details.subscribed };
        self.details = Details { subscribed, ..state.details() };
        self.default_send_as = state.default_send_as;
        self.stars = state.messages.stars;
    }
}

#[derive(Clone, Debug)]
pub struct Info<'a> {
    pub details: Details<'a>,
    pub count: i64,
    pub stream_dc: Option<i32>,
    pub ascending: bool,
    pub default_mute: Option<DefaultMute>,
    pub video: bool,
    pub unmuted_video_limit: i64,
    pub creator: bool,
}

impl<'a> Info<'a> {
    pub fn summary(&mut self, state: &Participants<'a>) {
        self.count = state.total;
        self.stream_dc = None;
        self.details = state.details();
        self.ascending = state.ascending;
        self.default_mute = Some(state.default_mute);
        self.video = state.video;
        self.unmuted_video_limit = state.unmuted_video_limit;
    }

    pub fn started(&mut self, state: &Participants<'a>) {
        self.count = state.total;
        self.details = Details { title: state.title, messages: Some(state.messages), ..Details::default() };
        self.ascending = true;
        self.default_mute.get_or_insert(state.default_mute);
        self.creator = state.creator;
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    Creator,
    Admin,
    Member,
}

pub fn admin_ids(members: &[(PeerId, Role)]) -> Vec<PeerId> {
    members.iter().filter_map(|&(id, role)| (role != Role::Member).then_some(id)).collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Row {
    Participant(usize),
    Stream,
}

#[derive(Debug)]
pub struct Stream {
    pub peer: PeerId,
    pub joined: i32,
    pub source: u32,
    pub endpoint: &'static str,
    pub mute: Mute,
}

pub fn append_stream(
    participant_ids: &[Option<PeerId>],
    chat: PeerId,
    joined: i32,
    mut compare: impl FnMut(Row, Row, &Stream) -> Ordering,
) -> (Stream, Vec<Row>) {
    let stream = Stream { peer: chat, joined, source: 100, endpoint: "unified", mute: Mute::FORCED };
    let mut rows: Vec<_> = participant_ids
        .iter()
        .enumerate()
        .filter_map(|(i, &id)| (id != Some(chat)).then_some(Row::Participant(i)))
        .collect();
    rows.push(Row::Stream);
    rows.sort_by(|&a, &b| compare(a, b, &stream));
    (stream, rows)
}
