#![forbid(unsafe_code)]

pub mod key;
pub mod limits;
pub mod source;

pub use key::{
    CanonicalDescriptor, ColorValue, Descriptor, NamedKeyError, ParsedNamedKey, SourceKind,
    content_id_for_bytes, derive_key, parse_named_key, sha256,
};
pub use limits::{
    BATCH_BYTE_BUDGET, DEFAULT_MAX_IN_FLIGHT, LONGEST_RENDER_SECONDS, MAX_FPS, MAXIMUM_BATCH_FRAMES,
    MAXIMUM_BATCH_STEP, MAXIMUM_COLORS, MAXIMUM_FRAME_BYTES, MAXIMUM_FRAME_INDEX, MAXIMUM_INSTANCES,
    MAXIMUM_JSON_SIZE, MAXIMUM_KEY_COLOR_NAME_BYTES, MAXIMUM_KEY_COLOR_PAIRS, MAXIMUM_KEY_PATH_LENGTH,
    MAXIMUM_OPTIONS_SIZE, MAXIMUM_REPLY_FRAME_BYTES, MAXIMUM_ROW_BYTES, MAXIMUM_SIDE,
    MAXIMUM_SURFACE_BYTES, MIN_FPS, SLOW_FRAME_SECONDS, TIMING_BYTES, batch_capacity, byte_count,
    is_valid_batch, is_valid_dimensions, is_valid_frame, is_valid_timing, mirror_rows_bgra,
};
pub use source::{Action, BatchSpec, FailureReason, FrameSource, OpenInfo, Reply, StepOutput};
