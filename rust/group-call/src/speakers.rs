use crate::{Mute, PeerId};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy, Debug)]
pub struct Peer {
    pub id: PeerId,
    pub raw_id: i64,
}

#[derive(Clone, Copy, Debug)]
pub struct Sources {
    pub peer: Option<Peer>,
    pub microphone: Option<u32>,
    pub presentation: Option<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Owner {
    pub peer: PeerId,
    pub presentation: bool,
}

pub fn record(mapping: &mut HashMap<u32, Owner>, participants: &[Sources]) {
    for participant in participants {
        let Some(peer) = participant.peer else { continue };
        if let Some(source) = participant.microphone {
            mapping.insert(source, Owner { peer: peer.id, presentation: false });
        }
        if let Some(source) = participant.presentation {
            mapping.insert(source, Owner { peer: peer.id, presentation: true });
        }
    }
}

pub fn users(requested: &HashSet<u32>, participants: &[Sources]) -> HashMap<u32, i64> {
    let mut result = HashMap::new();
    for participant in participants {
        let (Some(peer), Some(mic)) = (participant.peer, participant.microphone) else { continue };
        for source in [Some(mic), participant.presentation].into_iter().flatten() {
            if requested.contains(&source) {
                result.entry(source).or_insert(peer.raw_id);
            }
        }
    }
    result
}

#[derive(Clone, Copy, Debug)]
pub struct Level {
    pub peer: PeerId,
    pub source: u32,
    pub level: f32,
    pub voice: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Speaker {
    pub source: u32,
    pub timestamp: i32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct TimestampOverflow;

#[derive(Debug, Default)]
pub struct Speakers {
    pub active: HashMap<PeerId, Speaker>,
}

impl Speakers {
    pub fn update(&mut self, levels: &[Level], timestamp: i32) -> Result<Vec<usize>, TimestampOverflow> {
        let mut heard = HashSet::with_capacity(levels.len());
        let mut active = HashMap::new();
        let mut audible = Vec::new();
        for (index, level) in levels.iter().enumerate() {
            heard.insert(level.peer);
            if level.level > 0.1 && level.voice {
                active.insert(level.peer, Speaker { source: level.source, timestamp });
            }
            if level.level > 0.001 {
                audible.push(index);
            }
        }
        for (&peer, &previous) in &self.active {
            if let std::collections::hash_map::Entry::Vacant(slot) = active.entry(peer) {
                let elapsed = timestamp.checked_sub(previous.timestamp).ok_or(TimestampOverflow)?;
                if elapsed < if heard.contains(&peer) { 2 } else { 3 } {
                    slot.insert(previous);
                }
            }
        }
        self.active = active;
        Ok(audible)
    }

    pub fn report(&self, previous: &mut HashMap<PeerId, f64>, now: f64) -> HashMap<PeerId, u32> {
        let mut result = HashMap::new();
        for (&peer, speaker) in &self.active {
            if previous.get(&peer).is_some_and(|last| last + 1.0 >= now) {
                continue;
            }
            previous.insert(peer, now);
            result.insert(peer, speaker.source);
        }
        result
    }
}

pub fn volume(value: Option<i32>, muted_by_you: Option<bool>) -> Option<f64> {
    value.map(|v| f64::from(v) / 10000.0).or((muted_by_you == Some(true)).then_some(0.0))
}

pub fn self_mute(state: Option<Mute>, reconnecting_as_speaker: bool, rtc: bool) -> Option<Mute> {
    if reconnecting_as_speaker || !rtc { Some(Mute::FORCED) } else { state }
}
