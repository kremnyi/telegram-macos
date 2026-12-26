# The border between the app and its Rust modules

- **Build and test:** `cargo build --release -p telegram-bridge` and `cargo test -p telegram-bridge` in `rust/`. `packages/TelegramHost/build.py` and `Android/build.sh` build it themselves. The Mac app doesn't link it yet, its build has no step for it; the Mac tests that draw gifts need the first command.
- **One shared library:** the app already links static Rust libraries that stop the program at a panic. Linked after one of them, a static border can't catch a panic any more. This library brings its own Rust runtime and exports only the functions of `border.rs`.
- **A new module** is one safe file in `src/`, its C function in `src/border.rs`, one header in `include/` and its line in `telegram_bridge.h`, if every caller needs it.
- **`src/border.rs` is the only file with `unsafe`.** Each exported function starts with `fill_from_two`, which refuses wrong or overlapping memory, fills the answer with zeros and turns a panic into `TELEGRAM_BRIDGE_FAILED`. The helpers are the ones of Loom's `rust/bridge`. `tests/border.rs` looks for `unsafe` in every other file of the workspace.
