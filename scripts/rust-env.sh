# Source from repository root. Prefer the developer's normal Rust toolchain.
if ! command -v cargo >/dev/null && [[ -x .reference/cargo/bin/cargo ]]; then
    export CARGO_HOME="$PWD/.reference/cargo" RUSTUP_HOME="$PWD/.reference/rustup"
    export PATH="$CARGO_HOME/bin:$PATH"
fi
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}"
