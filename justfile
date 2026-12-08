# Interim runner until ros_node-rs#1 template lands: plain Rust image, workspace bind-mounted.
image := "rust:1-bookworm"
docker_run := "docker run --rm -u " + `id -u` + ":" + `id -g` + " -v " + justfile_directory() + ":/ws -w /ws -e CARGO_HOME=/ws/.cargo-home -e CARGO_TARGET_DIR=/ws/target " + image

# Run all core unit tests inside Docker (no ROS needed).
test *args:
    {{docker_run}} cargo test --workspace {{args}}

# Format check + clippy inside Docker.
lint:
    {{docker_run}} sh -c "cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings"
