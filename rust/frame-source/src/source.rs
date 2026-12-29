use crate::key::{
    CanonicalDescriptor, ColorValue, Descriptor, NamedKeyError, SourceKind, key_for_canonical,
    parse_named_key,
};
use crate::limits::{
    DEFAULT_MAX_IN_FLIGHT, MAXIMUM_FRAME_BYTES, MAXIMUM_JSON_SIZE, MAXIMUM_REPLY_FRAME_BYTES,
    MAXIMUM_ROW_BYTES, byte_count, is_valid_batch, is_valid_dimensions, is_valid_timing,
};
use std::collections::{HashMap, HashSet, VecDeque};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FailureReason {
    UnknownKey = 1,
    InvalidRequest = 2,
    LoadFailed = 3,
    HelperLost = 4,
    InvalidReply = 5,
    UnsupportedVideo = 6,
}

impl FailureReason {
    pub fn from_raw(raw: u8) -> Option<Self> {
        match raw {
            1 => Some(Self::UnknownKey),
            2 => Some(Self::InvalidRequest),
            3 => Some(Self::LoadFailed),
            4 => Some(Self::HelperLost),
            5 => Some(Self::InvalidReply),
            6 => Some(Self::UnsupportedVideo),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OpenInfo {
    pub width: u32,
    pub height: u32,
    pub frames: Option<usize>,
    pub rate: u32,
    pub tintable: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BatchSpec {
    pub frame: i32,
    pub count: i32,
    pub step: i32,
    pub width: i32,
    pub height: i32,
    pub bytes_per_row: i32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    LoadBytes { key: String, generation: u64 },
    CancelBytes { key: String, generation: u64 },
    HelperOpen { key: String, generation: u64 },
    CancelOpen { key: String, generation: u64 },
    HelperRender { request: u64, key: String, generation: u64, handle: i64, batch: BatchSpec },
    CancelRender { request: u64 },
    HelperClose { handle: i64 },
    ResolveName { key: String, generation: u64, prefix: String, name: String },
    DropBytes { key: String },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Reply {
    OpenReady { key: String, info: OpenInfo },
    OpenFailed { key: String, reason: FailureReason },
    FramesReady {
        request: u64,
        row_bytes: usize,
        mirror: bool,
        width: u32,
        height: u32,
        count: usize,
        is_last: bool,
    },
    FramesFailed { request: u64, reason: FailureReason },
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct StepOutput {
    pub actions: Vec<Action>,
    pub replies: Vec<Reply>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum EntryState {
    Closed,
    Resolving { generation: u64 },
    FetchingBytes { generation: u64 },
    OpeningHelper { generation: u64, attempt: u8, tintable: bool },
    Open { generation: u64, handle: Option<i64>, info: OpenInfo, start: i32, end: i32 },
    ReopeningHelper { generation: u64, info: OpenInfo, start: i32, end: i32 },
    Failed,
}

struct Entry {
    descriptor: Option<CanonicalDescriptor>,
    override_colors: Vec<ColorValue>,
    registrations: usize,
    is_resolved: bool,
    open_count: usize,
    state: EntryState,
}

struct InFlight {
    key: String,
    generation: u64,
    batch: BatchSpec,
    retried: bool,
    waiting_reopen: bool,
    dispatched: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
enum ActiveOp {
    Open { key: String, generation: u64 },
    Render { request: u64 },
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum QueuedOp {
    Open { key: String, generation: u64 },
    Render { request: u64 },
}

pub struct FrameSource {
    entries: HashMap<String, Entry>,
    requests: HashMap<u64, InFlight>,
    active_ops: HashSet<ActiveOp>,
    queued_ops: VecDeque<QueuedOp>,
    max_in_flight: usize,
    next_generation: u64,
}

impl Default for FrameSource {
    fn default() -> Self {
        Self::with_max_in_flight(DEFAULT_MAX_IN_FLIGHT)
    }
}

impl FrameSource {
    pub fn with_max_in_flight(max_in_flight: usize) -> Self {
        Self {
            entries: HashMap::new(),
            requests: HashMap::new(),
            active_ops: HashSet::new(),
            queued_ops: VecDeque::new(),
            max_in_flight: max_in_flight.max(1),
            next_generation: 0,
        }
    }

    pub fn register(&mut self, descriptor: Descriptor) -> Option<String> {
        let canonical = descriptor.canonicalize()?;
        let key = key_for_canonical(&canonical);
        let entry = self.entries.entry(key.clone()).or_insert_with(|| Entry {
            descriptor: Some(canonical),
            override_colors: Vec::new(),
            registrations: 0,
            is_resolved: false,
            open_count: 0,
            state: EntryState::Closed,
        });
        entry.registrations += 1;
        Some(key)
    }

    pub fn unregister(&mut self, key: &str) -> StepOutput {
        if let Some(entry) = self.entries.get_mut(key) {
            entry.registrations = entry.registrations.saturating_sub(1);
            if entry.registrations == 0 && entry.open_count == 0 && !entry.is_resolved {
                self.entries.remove(key);
            }
        }
        StepOutput::default()
    }

    pub fn descriptor(&self, key: &str) -> Option<&CanonicalDescriptor> {
        self.entries.get(key).and_then(|entry| entry.descriptor.as_ref())
    }

    pub fn open(&mut self, key: &str) -> StepOutput {
        let mut out = StepOutput::default();
        if let Some(entry) = self.entries.get_mut(key) {
            if entry.registrations == 0 && !entry.is_resolved {
                out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason: FailureReason::UnknownKey });
                return out;
            }
            if entry.descriptor.as_ref().is_some_and(|d| d.kind == SourceKind::VideoWebm) {
                out.replies.push(Reply::OpenFailed {
                    key: key.to_owned(),
                    reason: FailureReason::UnsupportedVideo,
                });
                return out;
            }
            entry.open_count += 1;
            match entry.state {
                EntryState::Resolving { .. }
                | EntryState::FetchingBytes { .. }
                | EntryState::OpeningHelper { .. } => {}
                EntryState::Open { info, .. } | EntryState::ReopeningHelper { info, .. } => {
                    out.replies.push(Reply::OpenReady { key: key.to_owned(), info });
                }
                EntryState::Closed | EntryState::Failed => {
                    self.next_generation += 1;
                    let generation = self.next_generation;
                    entry.state = EntryState::FetchingBytes { generation };
                    out.actions.push(Action::LoadBytes { key: key.to_owned(), generation });
                }
            }
            return out;
        }
        match parse_named_key(key) {
            Ok(parsed) => {
                self.next_generation += 1;
                let generation = self.next_generation;
                self.entries.insert(
                    key.to_owned(),
                    Entry {
                        descriptor: None,
                        override_colors: parsed.key_path_colors,
                        registrations: 0,
                        is_resolved: true,
                        open_count: 1,
                        state: EntryState::Resolving { generation },
                    },
                );
                out.actions.push(Action::ResolveName {
                    key: key.to_owned(),
                    generation,
                    prefix: parsed.prefix,
                    name: parsed.name,
                });
            }
            Err(NamedKeyError::NotNamed) => {
                out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason: FailureReason::UnknownKey });
            }
            Err(NamedKeyError::InvalidSyntax) => {
                out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason: FailureReason::InvalidRequest });
            }
        }
        out
    }

    pub fn resolved(&mut self, key: &str, generation: u64, descriptor: Descriptor) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        let EntryState::Resolving { generation: current } = entry.state else {
            return out;
        };
        if current != generation {
            return out;
        }
        let Some(canonical) = descriptor.with_override_colors(&entry.override_colors) else {
            self.entries.remove(key);
            out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason: FailureReason::InvalidRequest });
            return out;
        };
        if canonical.kind == SourceKind::VideoWebm {
            self.entries.remove(key);
            out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason: FailureReason::UnsupportedVideo });
            return out;
        }
        entry.descriptor = Some(canonical);
        entry.state = EntryState::FetchingBytes { generation };
        out.actions.push(Action::LoadBytes { key: key.to_owned(), generation });
        out
    }

    pub fn resolve_failed(&mut self, key: &str, generation: u64, reason: FailureReason) -> StepOutput {
        let mut out = StepOutput::default();
        let matches = self
            .entries
            .get(key)
            .is_some_and(|e| matches!(e.state, EntryState::Resolving { generation: g } if g == generation));
        if matches {
            self.entries.remove(key);
            out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason });
        }
        out
    }

    pub fn bytes_loaded(&mut self, key: &str, generation: u64, byte_len: usize, tintable: Option<bool>) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        let EntryState::FetchingBytes { generation: current } = entry.state else {
            return out;
        };
        if current != generation {
            return out;
        }
        if byte_len == 0 || byte_len > MAXIMUM_JSON_SIZE {
            self.fail_open_entry(key, FailureReason::InvalidRequest, &mut out);
            return out;
        }
        let resolved_tintable = tintable.unwrap_or_else(|| entry.descriptor.as_ref().is_some_and(|d| d.tintable));
        entry.state = EntryState::OpeningHelper { generation, attempt: 1, tintable: resolved_tintable };
        self.enqueue_open(key, generation);
        self.pump(&mut out);
        out
    }

    pub fn bytes_failed(&mut self, key: &str, generation: u64) -> StepOutput {
        let mut out = StepOutput::default();
        let matches = self
            .entries
            .get(key)
            .is_some_and(|e| matches!(e.state, EntryState::FetchingBytes { generation: g } if g == generation));
        if matches {
            self.fail_open_entry(key, FailureReason::LoadFailed, &mut out);
        }
        out
    }

    #[allow(clippy::too_many_arguments)]
    pub fn helper_opened(
        &mut self,
        key: &str,
        generation: u64,
        handle: i64,
        width: i32,
        height: i32,
        start: i32,
        end: i32,
        fps: i32,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        self.active_ops.remove(&ActiveOp::Open { key: key.to_owned(), generation });
        let Some(entry) = self.entries.get_mut(key) else {
            if handle > 0 {
                out.actions.push(Action::HelperClose { handle });
            }
            self.pump(&mut out);
            return out;
        };
        let valid = handle > 0
            && is_valid_dimensions(width, height)
            && is_valid_timing(start, end, fps)
            && end > start;
        match entry.state {
            EntryState::OpeningHelper { generation: current, tintable, .. } if current == generation => {
                if !valid {
                    if handle > 0 {
                        out.actions.push(Action::HelperClose { handle });
                    }
                    self.fail_open_entry(key, FailureReason::InvalidReply, &mut out);
                    self.pump(&mut out);
                    return out;
                }
                let info = OpenInfo {
                    width: width as u32,
                    height: height as u32,
                    frames: Some((end - start) as usize),
                    rate: fps as u32,
                    tintable,
                };
                entry.state = EntryState::Open { generation, handle: Some(handle), info, start, end };
                out.replies.push(Reply::OpenReady { key: key.to_owned(), info });
            }
            EntryState::ReopeningHelper { generation: current, info: old_info, start: old_start, end: old_end }
                if current == generation =>
            {
                let matches = valid
                    && start == old_start
                    && end == old_end
                    && fps as u32 == old_info.rate
                    && width as u32 == old_info.width
                    && height as u32 == old_info.height;
                if !matches {
                    if handle > 0 {
                        out.actions.push(Action::HelperClose { handle });
                    }
                    entry.state = EntryState::Failed;
                    self.fail_waiting_for(key, generation, FailureReason::InvalidReply, &mut out);
                    self.pump(&mut out);
                    return out;
                }
                entry.state = EntryState::Open {
                    generation,
                    handle: Some(handle),
                    info: old_info,
                    start,
                    end,
                };
                let mut waiting: Vec<u64> = self
                    .requests
                    .iter()
                    .filter(|(_, req)| req.key == key && req.generation == generation && req.waiting_reopen)
                    .map(|(&id, _)| id)
                    .collect();
                waiting.sort_unstable();
                for request in waiting {
                    if let Some(in_flight) = self.requests.get_mut(&request) {
                        in_flight.waiting_reopen = false;
                        in_flight.dispatched = false;
                        self.queued_ops.push_back(QueuedOp::Render { request });
                    }
                }
            }
            _ => {
                if handle > 0 {
                    out.actions.push(Action::HelperClose { handle });
                }
            }
        }
        self.pump(&mut out);
        out
    }

    pub fn helper_open_failed(
        &mut self,
        key: &str,
        generation: u64,
        reason: FailureReason,
        retryable: bool,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        self.active_ops.remove(&ActiveOp::Open { key: key.to_owned(), generation });
        let Some(entry) = self.entries.get_mut(key) else {
            self.pump(&mut out);
            return out;
        };
        match entry.state {
            EntryState::OpeningHelper { generation: current, attempt, tintable } if current == generation => {
                if retryable && attempt == 1 {
                    entry.state = EntryState::OpeningHelper { generation, attempt: 2, tintable };
                    self.enqueue_open(key, generation);
                } else {
                    self.fail_open_entry(key, reason, &mut out);
                }
            }
            EntryState::ReopeningHelper { generation: current, info, start, end } if current == generation => {
                if reason == FailureReason::InvalidReply {
                    entry.state = EntryState::Failed;
                } else {
                    entry.state = EntryState::Open { generation, handle: None, info, start, end };
                }
                self.fail_waiting_for(key, generation, reason, &mut out);
            }
            _ => {}
        }
        self.pump(&mut out);
        out
    }

    #[allow(clippy::too_many_arguments)]
    pub fn frames(
        &mut self,
        request: u64,
        key: &str,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        if request == 0 || self.requests.contains_key(&request) {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidRequest });
            return out;
        }
        let Some(entry) = self.entries.get_mut(key) else {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::UnknownKey });
            return out;
        };
        let (generation, handle, info, start, end, already_reopening) = match entry.state {
            EntryState::Open { generation, handle, info, start, end } => (generation, handle, info, start, end, false),
            EntryState::ReopeningHelper { generation, info, start, end } => (generation, None, info, start, end, true),
            _ => {
                out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidRequest });
                return out;
            }
        };
        let Some(batch) = Self::checked_batch(first, count, step, width, height, start, end) else {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidRequest });
            return out;
        };
        if handle.is_some() {
            self.requests.insert(
                request,
                InFlight {
                    key: key.to_owned(),
                    generation,
                    batch,
                    retried: false,
                    waiting_reopen: false,
                    dispatched: false,
                },
            );
            self.queued_ops.push_back(QueuedOp::Render { request });
        } else {
            self.requests.insert(
                request,
                InFlight {
                    key: key.to_owned(),
                    generation,
                    batch,
                    retried: true,
                    waiting_reopen: true,
                    dispatched: false,
                },
            );
            if !already_reopening {
                entry.state = EntryState::ReopeningHelper { generation, info, start, end };
                self.enqueue_open(key, generation);
            }
        }
        self.pump(&mut out);
        out
    }

    pub fn helper_frames_ok(&mut self, request: u64, row_bytes: usize, byte_len: usize) -> StepOutput {
        let mut out = StepOutput::default();
        self.active_ops.remove(&ActiveOp::Render { request });
        let Some(in_flight) = self.requests.remove(&request) else {
            self.pump(&mut out);
            return out;
        };
        let Some(entry) = self.entries.get(&in_flight.key) else {
            self.pump(&mut out);
            return out;
        };
        let end = match entry.state {
            EntryState::Open { generation, end, .. } | EntryState::ReopeningHelper { generation, end, .. }
                if generation == in_flight.generation =>
            {
                end
            }
            _ => {
                self.pump(&mut out);
                return out;
            }
        };
        let width = in_flight.batch.width as usize;
        let height = in_flight.batch.height as usize;
        let count = in_flight.batch.count as usize;
        let min_row = width.checked_mul(4);
        let frame_bytes = row_bytes.checked_mul(height);
        let expected = frame_bytes.and_then(|size| size.checked_mul(count));
        let fits = min_row.is_some_and(|min_row| row_bytes >= min_row)
            && row_bytes <= MAXIMUM_ROW_BYTES
            && row_bytes % 4 == 0
            && frame_bytes.is_some_and(|size| size <= MAXIMUM_FRAME_BYTES)
            && expected == Some(byte_len);
        if fits {
            let mirror = entry.descriptor.as_ref().is_some_and(|d| d.mirror);
            let last_frame = in_flight.batch.frame + (in_flight.batch.count - 1) * in_flight.batch.step;
            let is_last = last_frame >= end - 1;
            out.replies.push(Reply::FramesReady {
                request,
                row_bytes,
                mirror,
                width: in_flight.batch.width as u32,
                height: in_flight.batch.height as u32,
                count,
                is_last,
            });
        } else {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidReply });
        }
        self.pump(&mut out);
        out
    }

    pub fn helper_frames_failed(
        &mut self,
        request: u64,
        reason: FailureReason,
        retryable: bool,
        drop_handle: bool,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        self.active_ops.remove(&ActiveOp::Render { request });
        let Some(mut in_flight) = self.requests.remove(&request) else {
            self.pump(&mut out);
            return out;
        };
        let Some(entry) = self.entries.get_mut(&in_flight.key) else {
            self.pump(&mut out);
            return out;
        };
        let same_gen = match entry.state {
            EntryState::Open { generation, .. } | EntryState::ReopeningHelper { generation, .. } => {
                generation == in_flight.generation
            }
            _ => false,
        };
        if !same_gen {
            self.pump(&mut out);
            return out;
        }
        if retryable && !in_flight.retried {
            in_flight.retried = true;
            in_flight.waiting_reopen = true;
            in_flight.dispatched = false;
            let key = in_flight.key.clone();
            let generation = in_flight.generation;
            self.requests.insert(request, in_flight);
            if let EntryState::Open { info, start, end, .. } = entry.state {
                entry.state = EntryState::ReopeningHelper { generation, info, start, end };
                self.enqueue_open(&key, generation);
            }
            self.pump(&mut out);
            return out;
        }
        if drop_handle
            && let EntryState::Open { generation, info, start, end, .. } = entry.state
        {
            entry.state = EntryState::Open { generation, handle: None, info, start, end };
        }
        out.replies.push(Reply::FramesFailed { request, reason });
        self.pump(&mut out);
        out
    }

    pub fn helper_lost(&mut self) {
        for entry in self.entries.values_mut() {
            if let EntryState::Open { handle, .. } = &mut entry.state {
                *handle = None;
            }
        }
    }

    pub fn invalidate_handles(&mut self, handles: &[i64]) {
        if handles.is_empty() {
            self.helper_lost();
            return;
        }
        for entry in self.entries.values_mut() {
            if let EntryState::Open { handle: Some(current), .. } = &mut entry.state
                && handles.contains(current)
            {
                if let EntryState::Open { handle, .. } = &mut entry.state {
                    *handle = None;
                }
            }
        }
    }

    pub fn close(&mut self, key: &str) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        if entry.open_count > 0 {
            entry.open_count -= 1;
            if entry.open_count > 0 {
                return out;
            }
        }
        let state = entry.state;
        entry.state = EntryState::Closed;
        let drop_entry = entry.registrations == 0;
        match state {
            EntryState::Closed | EntryState::Failed => {
                if drop_entry {
                    self.entries.remove(key);
                }
                return out;
            }
            EntryState::Resolving { .. } => {}
            EntryState::FetchingBytes { generation } => {
                out.actions.push(Action::CancelBytes { key: key.to_owned(), generation });
            }
            EntryState::OpeningHelper { generation, .. } | EntryState::ReopeningHelper { generation, .. } => {
                self.queued_ops.retain(|op| {
                    !matches!(op, QueuedOp::Open { key: k, generation: g } if k == key && *g == generation)
                });
                if self.active_ops.contains(&ActiveOp::Open { key: key.to_owned(), generation }) {
                    out.actions.push(Action::CancelOpen { key: key.to_owned(), generation });
                }
            }
            EntryState::Open { handle: Some(handle), .. } => {
                out.actions.push(Action::HelperClose { handle });
            }
            EntryState::Open { handle: None, .. } => {}
        }
        out.actions.push(Action::DropBytes { key: key.to_owned() });
        if drop_entry {
            self.entries.remove(key);
        }
        let mut cancelled: Vec<u64> = self
            .requests
            .iter()
            .filter(|(_, req)| req.key == key)
            .map(|(&id, _)| id)
            .collect();
        cancelled.sort_unstable();
        for request in cancelled {
            self.requests.remove(&request);
            self.queued_ops.retain(|op| !matches!(op, QueuedOp::Render { request: r } if *r == request));
            if self.active_ops.contains(&ActiveOp::Render { request }) {
                out.actions.push(Action::CancelRender { request });
            }
        }
        self.pump(&mut out);
        out
    }

    fn fail_open_entry(&mut self, key: &str, reason: FailureReason, out: &mut StepOutput) {
        if let Some(entry) = self.entries.get_mut(key) {
            entry.open_count = 0;
            entry.state = EntryState::Failed;
            if entry.registrations == 0 {
                self.entries.remove(key);
            }
        }
        out.actions.push(Action::DropBytes { key: key.to_owned() });
        out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason });
    }

    fn enqueue_open(&mut self, key: &str, generation: u64) {
        let already = self.queued_ops.iter().any(|op| {
            matches!(op, QueuedOp::Open { key: k, generation: g } if k == key && *g == generation)
        });
        if !already {
            self.queued_ops.push_back(QueuedOp::Open { key: key.to_owned(), generation });
        }
    }

    fn pump(&mut self, out: &mut StepOutput) {
        while self.active_ops.len() < self.max_in_flight {
            let Some(op) = self.queued_ops.pop_front() else {
                break;
            };
            match op {
                QueuedOp::Open { key, generation } => {
                    let still_waiting = self.entries.get(&key).is_some_and(|e| {
                        matches!(
                            e.state,
                            EntryState::OpeningHelper { generation: g, .. }
                                | EntryState::ReopeningHelper { generation: g, .. }
                                if g == generation
                        )
                    });
                    if !still_waiting {
                        continue;
                    }
                    let active = ActiveOp::Open { key: key.clone(), generation };
                    if self.active_ops.insert(active) {
                        out.actions.push(Action::HelperOpen { key, generation });
                    }
                }
                QueuedOp::Render { request } => {
                    let Some(req) = self.requests.get_mut(&request) else {
                        continue;
                    };
                    if req.waiting_reopen || req.dispatched {
                        continue;
                    }
                    let Some(handle) = self.entries.get(&req.key).and_then(|e| match e.state {
                        EntryState::Open { generation, handle: Some(h), .. } if generation == req.generation => Some(h),
                        _ => None,
                    }) else {
                        continue;
                    };
                    req.dispatched = true;
                    self.active_ops.insert(ActiveOp::Render { request });
                    out.actions.push(Action::HelperRender {
                        request,
                        key: req.key.clone(),
                        generation: req.generation,
                        handle,
                        batch: req.batch,
                    });
                }
            }
        }
    }

    fn fail_waiting_for(&mut self, key: &str, generation: u64, reason: FailureReason, out: &mut StepOutput) {
        let mut ids: Vec<u64> = self
            .requests
            .iter()
            .filter(|(_, req)| req.key == key && req.generation == generation && req.waiting_reopen)
            .map(|(&id, _)| id)
            .collect();
        ids.sort_unstable();
        for request in ids {
            self.requests.remove(&request);
            out.replies.push(Reply::FramesFailed { request, reason });
        }
    }

    fn checked_batch(
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
        start: i32,
        end: i32,
    ) -> Option<BatchSpec> {
        let first_i32 = i32::try_from(first).ok()?;
        let count_i32 = i32::try_from(count).ok()?;
        let step_i32 = i32::try_from(step).ok()?;
        let width_i32 = i32::try_from(width).ok()?;
        let height_i32 = i32::try_from(height).ok()?;
        let row_bytes = width_i32.checked_mul(4)?;
        let lottie_frame = start.checked_add(first_i32)?;
        if !is_valid_batch(lottie_frame, count_i32, step_i32, width_i32, height_i32, row_bytes) {
            return None;
        }
        let frame_bytes = byte_count(height_i32, row_bytes)?;
        let total_bytes = frame_bytes.checked_mul(count)?;
        if total_bytes > MAXIMUM_REPLY_FRAME_BYTES {
            return None;
        }
        let span = count_i32.checked_sub(1)?.checked_mul(step_i32)?;
        let last = lottie_frame.checked_add(span)?;
        if last >= end {
            return None;
        }
        Some(BatchSpec {
            frame: lottie_frame,
            count: count_i32,
            step: step_i32,
            width: width_i32,
            height: height_i32,
            bytes_per_row: row_bytes,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::key::{ColorValue, SourceKind};
    use crate::limits::MAXIMUM_SIDE;

    fn lottie(id: &str, tintable: bool) -> Descriptor {
        Descriptor {
            kind: SourceKind::Lottie,
            content_id: id.into(),
            tintable,
            fitz_modifier: None,
            color: None,
            key_path_colors: Vec::new(),
            mirror: false,
        }
    }

    #[test]
    fn hundred_identical_pictures_open_once_and_refcount_close() {
        let mut source = FrameSource::default();
        let keys: Vec<String> = (0..100).map(|_| source.register(lottie("emoji/42", true)).unwrap()).collect();
        assert!(keys.iter().all(|k| k == &keys[0]));
        let key = &keys[0];

        let first = source.open(key);
        assert_eq!(first.actions, vec![Action::LoadBytes { key: key.clone(), generation: 1 }]);
        assert!(first.replies.is_empty());

        for _ in 1..100 {
            let dup = source.open(key);
            assert!(dup.actions.is_empty());
            assert!(dup.replies.is_empty());
        }

        let loaded = source.bytes_loaded(key, 1, 2048, None);
        assert_eq!(loaded.actions, vec![Action::HelperOpen { key: key.clone(), generation: 1 }]);
        let opened = source.helper_opened(key, 1, 7, 512, 512, 0, 60, 60);
        let expected = OpenInfo { width: 512, height: 512, frames: Some(60), rate: 60, tintable: true };
        assert_eq!(opened.replies, vec![Reply::OpenReady { key: key.clone(), info: expected }]);

        let again = source.open(key);
        assert!(again.actions.is_empty());
        assert_eq!(again.replies, vec![Reply::OpenReady { key: key.clone(), info: expected }]);

        for _ in 0..100 {
            assert!(source.close(key).actions.is_empty());
        }
        assert_eq!(source.close(key).actions, vec![Action::HelperClose { handle: 7 }, Action::DropBytes { key: key.clone() }]);
    }

    #[test]
    fn registration_lifecycle_shared_owners_and_open_survives_until_close() {
        let mut source = FrameSource::default();
        let k1 = source.register(lottie("shared/1", false)).unwrap();
        let k2 = source.register(lottie("shared/1", false)).unwrap();
        assert_eq!(k1, k2);

        source.unregister(&k1);
        let open_while_second_lives = source.open(&k2);
        assert_eq!(open_while_second_lives.actions, vec![Action::LoadBytes { key: k2.clone(), generation: 1 }]);
        source.bytes_loaded(&k2, 1, 512, None);
        source.helper_opened(&k2, 1, 5, 64, 64, 0, 10, 30);

        source.unregister(&k2);
        let frame_while_open = source.frames(1, &k2, 0, 1, 1, 32, 32);
        assert!(matches!(frame_while_open.actions[0], Action::HelperRender { request: 1, handle: 5, .. }));
        let ready = source.helper_frames_ok(1, 128, 128 * 32);
        assert_eq!(
            ready.replies,
            vec![Reply::FramesReady {
                request: 1,
                row_bytes: 128,
                mirror: false,
                width: 32,
                height: 32,
                count: 1,
                is_last: false,
            }]
        );

        let new_open_after_drop = source.open(&k2);
        assert_eq!(
            new_open_after_drop.replies,
            vec![Reply::OpenFailed { key: k2.clone(), reason: FailureReason::UnknownKey }]
        );

        assert_eq!(source.close(&k2).actions, vec![Action::HelperClose { handle: 5 }, Action::DropBytes { key: k2.clone() }]);
        let reopen_after_close = source.open(&k2);
        assert_eq!(
            reopen_after_close.replies,
            vec![Reply::OpenFailed { key: k2, reason: FailureReason::UnknownKey }]
        );
    }

    #[test]
    fn hundred_opens_ninety_closes_drops_queued_before_helper() {
        let mut source = FrameSource::with_max_in_flight(16);
        let keys: Vec<String> = (0..100).map(|i| source.register(lottie(&format!("item/{i}"), false)).unwrap()).collect();

        let mut started_by_helper = Vec::new();
        for (i, key) in keys.iter().enumerate() {
            source.open(key);
            let out = source.bytes_loaded(key, (i + 1) as u64, 256, None);
            for action in out.actions {
                if let Action::HelperOpen { key, .. } = action {
                    started_by_helper.push(key);
                }
            }
        }
        assert_eq!(started_by_helper.len(), 16);

        let mut cancelled_active = 0;
        let mut pumped_opens = Vec::new();
        for key in &keys[10..100] {
            let out = source.close(key);
            for action in out.actions {
                match action {
                    Action::CancelOpen { .. } => cancelled_active += 1,
                    Action::HelperOpen { key, .. } => pumped_opens.push(key),
                    _ => {}
                }
            }
        }
        assert_eq!(cancelled_active, 6);
        assert!(pumped_opens.is_empty());

        for (i, key) in keys[10..16].iter().enumerate() {
            let out = source.helper_open_failed(key, (i + 11) as u64, FailureReason::LoadFailed, false);
            assert!(out.actions.is_empty());
            assert!(out.replies.is_empty());
        }

        for (i, key) in keys[..10].iter().enumerate() {
            let out = source.helper_opened(key, (i + 1) as u64, (i + 100) as i64, 64, 64, 0, 10, 30);
            assert_eq!(out.replies.len(), 1);
            assert!(out.actions.is_empty());
        }

        let mut source2 = FrameSource::with_max_in_flight(16);
        let keys2: Vec<String> = (0..100).map(|i| source2.register(lottie(&format!("tail/{i}"), false)).unwrap()).collect();
        for (i, key) in keys2.iter().enumerate() {
            source2.open(key);
            source2.bytes_loaded(key, (i + 1) as u64, 256, None);
        }
        for key in &keys2[..90] {
            source2.close(key);
        }
        let mut pumped_tail = Vec::new();
        for (i, key) in keys2[..16].iter().enumerate() {
            let out = source2.helper_open_failed(key, (i + 1) as u64, FailureReason::LoadFailed, false);
            for action in out.actions {
                if let Action::HelperOpen { key, .. } = action {
                    pumped_tail.push(key);
                }
            }
        }
        assert_eq!(pumped_tail, keys2[90..100].to_vec());
    }

    #[test]
    fn prefix_resolve_and_bracket_colors_work_and_refcount() {
        let mut source = FrameSource::default();
        let raw = "app.device_safari[Com 2.Com 2.Заливка 1=0079FF]";
        let first = source.open(raw);
        assert_eq!(
            first.actions,
            vec![Action::ResolveName {
                key: raw.into(),
                generation: 1,
                prefix: "app".into(),
                name: "device_safari".into(),
            }]
        );
        let second = source.open(raw);
        assert!(second.actions.is_empty());
        assert!(second.replies.is_empty());

        let resolved = source.resolved(raw, 1, lottie("local/device_safari", true));
        assert_eq!(resolved.actions, vec![Action::LoadBytes { key: raw.into(), generation: 1 }]);
        let desc = source.descriptor(raw).unwrap();
        assert_eq!(desc.key_path_colors.len(), 1);
        assert_eq!(desc.key_path_colors[0].key_path, "Com 2.Com 2.Заливка 1");

        source.bytes_loaded(raw, 1, 512, None);
        let opened = source.helper_opened(raw, 1, 77, 128, 128, 0, 20, 60);
        assert_eq!(
            opened.replies,
            vec![Reply::OpenReady {
                key: raw.into(),
                info: OpenInfo { width: 128, height: 128, frames: Some(20), rate: 60, tintable: true },
            }]
        );

        assert!(source.close(raw).actions.is_empty());
        assert_eq!(source.close(raw).actions, vec![Action::HelperClose { handle: 77 }, Action::DropBytes { key: raw.into() }]);

        let bad_syntax = source.open("app.bad[unclosed=0079FF");
        assert!(bad_syntax.actions.is_empty());
        assert_eq!(
            bad_syntax.replies,
            vec![Reply::OpenFailed { key: "app.bad[unclosed=0079FF".into(), reason: FailureReason::InvalidRequest }]
        );

        let missing = source.open("app.missing");
        assert_eq!(missing.actions.len(), 1);
        let failed = source.resolve_failed("app.missing", 2, FailureReason::UnknownKey);
        assert_eq!(
            failed.replies,
            vec![Reply::OpenFailed { key: "app.missing".into(), reason: FailureReason::UnknownKey }]
        );
    }

    #[test]
    fn two_sizes_of_one_key_render_concurrently_on_one_handle() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("sticker/9", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 1024, None);
        source.helper_opened(&key, 1, 11, 512, 512, 0, 30, 30);

        let small = source.frames(1, &key, 0, 4, 1, 32, 32);
        let big = source.frames(2, &key, 28, 2, 1, 128, 128);
        assert_eq!(
            small.actions,
            vec![Action::HelperRender {
                request: 1,
                key: key.clone(),
                generation: 1,
                handle: 11,
                batch: BatchSpec { frame: 0, count: 4, step: 1, width: 32, height: 32, bytes_per_row: 128 },
            }]
        );
        assert_eq!(
            big.actions,
            vec![Action::HelperRender {
                request: 2,
                key: key.clone(),
                generation: 1,
                handle: 11,
                batch: BatchSpec { frame: 28, count: 2, step: 1, width: 128, height: 128, bytes_per_row: 512 },
            }]
        );

        let r1 = source.helper_frames_ok(1, 128, 128 * 32 * 4);
        let r2 = source.helper_frames_ok(2, 512, 512 * 128 * 2);
        assert_eq!(
            r1.replies,
            vec![Reply::FramesReady {
                request: 1,
                row_bytes: 128,
                mirror: false,
                width: 32,
                height: 32,
                count: 4,
                is_last: false,
            }]
        );
        assert_eq!(
            r2.replies,
            vec![Reply::FramesReady {
                request: 2,
                row_bytes: 512,
                mirror: false,
                width: 128,
                height: 128,
                count: 2,
                is_last: true,
            }]
        );
    }

    #[test]
    fn closed_key_cancels_pending_work_ignores_late_replies_and_can_reopen() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("remote/duck", false)).unwrap();

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 1 }]
        );
        assert_eq!(
            source.close(&key).actions,
            vec![Action::CancelBytes { key: key.clone(), generation: 1 }, Action::DropBytes { key: key.clone() }]
        );
        assert!(source.bytes_loaded(&key, 1, 512, None).actions.is_empty());

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 2 }]
        );
        assert_eq!(
            source.bytes_loaded(&key, 2, 512, None).actions,
            vec![Action::HelperOpen { key: key.clone(), generation: 2 }]
        );
        assert_eq!(
            source.close(&key).actions,
            vec![Action::CancelOpen { key: key.clone(), generation: 2 }, Action::DropBytes { key: key.clone() }]
        );
        let late_open = source.helper_opened(&key, 2, 99, 64, 64, 0, 10, 30);
        assert_eq!(late_open.actions, vec![Action::HelperClose { handle: 99 }]);
        assert!(late_open.replies.is_empty());

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 3 }]
        );
        source.bytes_loaded(&key, 3, 512, None);
        let opened = source.helper_opened(&key, 3, 100, 64, 64, 0, 10, 30);
        assert_eq!(opened.replies.len(), 1);
        source.frames(5, &key, 0, 2, 1, 64, 64);

        let closed = source.close(&key);
        assert_eq!(
            closed.actions,
            vec![
                Action::HelperClose { handle: 100 },
                Action::DropBytes { key: key.clone() },
                Action::CancelRender { request: 5 },
            ]
        );
        assert!(source.helper_frames_ok(5, 256, 256 * 64 * 2).replies.is_empty());
        assert!(source.helper_frames_failed(5, FailureReason::HelperLost, true, true).replies.is_empty());

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 4 }]
        );
    }

    #[test]
    fn helper_loss_reopens_and_retries_once_then_fails() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("sticker/crash", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 1000, None);

        let retry_open = source.helper_open_failed(&key, 1, FailureReason::HelperLost, true);
        assert_eq!(retry_open.actions, vec![Action::HelperOpen { key: key.clone(), generation: 1 }]);
        assert!(retry_open.replies.is_empty());

        let second_open_fail = source.helper_open_failed(&key, 1, FailureReason::HelperLost, true);
        assert_eq!(second_open_fail.actions, vec![Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            second_open_fail.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::HelperLost }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 2, 1000, None);
        let invalid_open = source.helper_open_failed(&key, 2, FailureReason::InvalidReply, false);
        assert_eq!(invalid_open.actions, vec![Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            invalid_open.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidReply }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 3, 1000, None);
        source.helper_opened(&key, 3, 10, 64, 64, 0, 20, 30);

        source.frames(1, &key, 0, 1, 1, 64, 64);
        source.frames(2, &key, 1, 1, 1, 64, 64);
        let lost1 = source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert_eq!(lost1.actions, vec![Action::HelperOpen { key: key.clone(), generation: 3 }]);
        assert!(lost1.replies.is_empty());
        let lost2 = source.helper_frames_failed(2, FailureReason::HelperLost, true, true);
        assert!(lost2.actions.is_empty());
        assert!(lost2.replies.is_empty());

        let reopened = source.helper_opened(&key, 3, 20, 64, 64, 0, 20, 30);
        assert_eq!(reopened.actions.len(), 2);
        assert!(matches!(reopened.actions[0], Action::HelperRender { request: 1, handle: 20, .. }));
        assert!(matches!(reopened.actions[1], Action::HelperRender { request: 2, handle: 20, .. }));

        let done1 = source.helper_frames_ok(1, 256, 256 * 64);
        assert_eq!(done1.replies.len(), 1);
        let lost2_again = source.helper_frames_failed(2, FailureReason::HelperLost, true, true);
        assert!(lost2_again.actions.is_empty());
        assert_eq!(
            lost2_again.replies,
            vec![Reply::FramesFailed { request: 2, reason: FailureReason::HelperLost }]
        );
    }

    #[test]
    fn video_webm_fails_with_clear_reason_without_opening_helper() {
        let mut source = FrameSource::default();
        let key = source
            .register(Descriptor {
                kind: SourceKind::VideoWebm,
                content_id: "media/0/777".into(),
                tintable: false,
                fitz_modifier: None,
                color: None,
                key_path_colors: Vec::new(),
                mirror: false,
            })
            .unwrap();
        let out = source.open(&key);
        assert!(out.actions.is_empty());
        assert_eq!(
            out.replies,
            vec![Reply::OpenFailed { key, reason: FailureReason::UnsupportedVideo }]
        );
    }

    #[test]
    fn invalid_limits_and_bad_helper_replies_are_rejected() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("bad/limits", false)).unwrap();

        assert_eq!(
            source.open("unknown").replies,
            vec![Reply::OpenFailed { key: "unknown".into(), reason: FailureReason::UnknownKey }]
        );

        source.open(&key);
        let empty = source.bytes_loaded(&key, 1, 0, None);
        assert_eq!(
            empty.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidRequest }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 2, 100, None);
        let bad_open = source.helper_opened(&key, 2, 5, 0, 64, 0, 10, 30);
        assert_eq!(bad_open.actions, vec![Action::HelperClose { handle: 5 }, Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            bad_open.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidReply }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 3, 100, None);
        let zero_frames = source.helper_opened(&key, 3, 6, 64, 64, 10, 10, 30);
        assert_eq!(zero_frames.actions, vec![Action::HelperClose { handle: 6 }, Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            zero_frames.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidReply }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 4, 100, None);
        source.helper_opened(&key, 4, 7, 64, 64, 0, 10, 30);

        for (req, first, count, step, w, h) in [
            (1, 0, 0, 1, 64, 64),
            (2, 0, 5, 1, 64, 64),
            (3, 0, 2, 3, 64, 64),
            (4, 10, 1, 1, 64, 64),
            (5, 9, 2, 1, 64, 64),
            (6, 0, 1, 1, 0, 64),
            (7, 0, 1, 1, (MAXIMUM_SIDE + 1) as u32, 64),
            (8, 0, 2, 1, 1024, 1024),
            (9, 0, 1, 1, 4096, 4096),
        ] {
            let out = source.frames(req, &key, first, count, step, w, h);
            assert!(out.actions.is_empty(), "req {req}");
            assert_eq!(
                out.replies,
                vec![Reply::FramesFailed { request: req, reason: FailureReason::InvalidRequest }],
                "req {req}"
            );
        }

        let max_fit = source.frames(10, &key, 0, 1, 1, 4096, 4095);
        assert_eq!(max_fit.actions.len(), 1);
        assert!(max_fit.replies.is_empty());

        source.frames(50, &key, 0, 2, 1, 8, 8);
        let bad_bytes = source.helper_frames_ok(50, 32, 32 * 8 * 2 - 1);
        assert_eq!(
            bad_bytes.replies,
            vec![Reply::FramesFailed { request: 50, reason: FailureReason::InvalidReply }]
        );

        source.frames(51, &key, 0, 1, 1, 8, 8);
        let bad_row = source.helper_frames_ok(51, 30, 30 * 8);
        assert_eq!(
            bad_row.replies,
            vec![Reply::FramesFailed { request: 51, reason: FailureReason::InvalidReply }]
        );
    }

    #[test]
    fn invalidate_handles_clears_only_dead_handles_and_reopens_with_mirror() {
        let mut source = FrameSource::default();
        let mut desc = lottie("mirror/1", false);
        desc.mirror = true;
        desc.key_path_colors = vec![ColorValue::new("a.**".into(), 1.0, 0.0, 0.0).unwrap()];
        let k1 = source.register(desc).unwrap();
        let k2 = source.register(lottie("alive/2", false)).unwrap();
        source.open(&k1);
        source.bytes_loaded(&k1, 1, 100, None);
        source.helper_opened(&k1, 1, 42, 64, 64, 0, 10, 30);
        source.open(&k2);
        source.bytes_loaded(&k2, 2, 100, None);
        source.helper_opened(&k2, 2, 43, 64, 64, 0, 10, 30);

        source.invalidate_handles(&[42]);

        let ask2 = source.frames(9, &k2, 0, 1, 1, 32, 32);
        assert!(matches!(ask2.actions[0], Action::HelperRender { request: 9, handle: 43, .. }));

        let ask1 = source.frames(1, &k1, 0, 1, 1, 32, 32);
        assert_eq!(ask1.actions, vec![Action::HelperOpen { key: k1.clone(), generation: 1 }]);
        let reopened = source.helper_opened(&k1, 1, 44, 64, 64, 0, 10, 30);
        assert!(matches!(reopened.actions[0], Action::HelperRender { request: 1, handle: 44, .. }));
        let ready = source.helper_frames_ok(1, 128, 128 * 32);
        assert_eq!(
            ready.replies,
            vec![Reply::FramesReady {
                request: 1,
                row_bytes: 128,
                mirror: true,
                width: 32,
                height: 32,
                count: 1,
                is_last: false,
            }]
        );
    }

    #[test]
    fn mismatched_reopen_metadata_closes_handle_and_fails_waiting_requests() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("changing/1", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 100, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 30, 30);
        source.frames(1, &key, 0, 1, 1, 32, 32);
        source.helper_frames_failed(1, FailureReason::HelperLost, true, true);

        let bad = source.helper_opened(&key, 1, 11, 64, 64, 0, 15, 30);
        assert_eq!(bad.actions, vec![Action::HelperClose { handle: 11 }]);
        assert_eq!(
            bad.replies,
            vec![Reply::FramesFailed { request: 1, reason: FailureReason::InvalidReply }]
        );
    }

    #[test]
    fn loaded_tintable_overrides_descriptor_and_survives_open_retry() {
        let mut source = FrameSource::default();
        let k_false = source.register(lottie("emoji/dynamic_true", false)).unwrap();
        source.open(&k_false);
        source.bytes_loaded(&k_false, 1, 128, Some(true));
        source.helper_open_failed(&k_false, 1, FailureReason::HelperLost, true);
        let opened = source.helper_opened(&k_false, 1, 50, 64, 64, 0, 10, 30);
        assert_eq!(
            opened.replies,
            vec![Reply::OpenReady {
                key: k_false,
                info: OpenInfo { width: 64, height: 64, frames: Some(10), rate: 30, tintable: true },
            }]
        );

        let k_true = source.register(lottie("emoji/dynamic_false", true)).unwrap();
        source.open(&k_true);
        source.bytes_loaded(&k_true, 2, 128, Some(false));
        let opened2 = source.helper_opened(&k_true, 2, 51, 64, 64, 0, 10, 30);
        assert_eq!(
            opened2.replies,
            vec![Reply::OpenReady {
                key: k_true,
                info: OpenInfo { width: 64, height: 64, frames: Some(10), rate: 30, tintable: false },
            }]
        );
    }
}
