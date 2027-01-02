use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_video_message::Machine;

pub fn open(path: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || Some(Mutex::new(Machine::new(std::str::from_utf8(path).ok()?))),
    )
}

pub fn step(id: u64, event: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        find::<Mutex<Machine>>(id)?
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .step(event)
    })
}

#[cfg(test)]
mod tests {
    use crate::helper_rules::rules;

    #[test]
    fn a_video_message_is_held_and_stepped() {
        let text = format!("{:?}", rules(0, &[32, b'a']));
        let id = text.split(['{', ':', ',']).nth(2).unwrap().trim().parse().unwrap();
        assert_eq!(rules(id, &[33, 0]).state, 0);
        assert_ne!(rules(id, &[33, 14]).state, 0);
        assert_ne!(rules(0, &[33, 0]).state, 0);
        assert_ne!(rules(0, &[32, 0xff]).state, 0);
        assert!(loom_bridge::loom_bridge_free(id));
        assert_ne!(rules(id, &[33, 0]).state, 0);
    }
}
