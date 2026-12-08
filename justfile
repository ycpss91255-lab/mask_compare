# Interim runner until ros_node-rs#1 template lands: plain Rust dev image, workspace bind-mounted.
image := "mask_compare-dev"
docker_run := "docker run --rm -u " + `id -u` + ":" + `id -g` + " -v " + justfile_directory() + ":/ws -w /ws -e CARGO_HOME=/ws/.cargo-home -e CARGO_TARGET_DIR=/ws/target " + image

# Build the dev image (Rust + clippy + rustfmt).
build:
    docker build -q -t {{image}} -f docker/dev.Dockerfile docker

# Run all core unit tests, then the CI gate workflow check, inside Docker (no ROS needed).
test *args: build
    {{docker_run}} cargo test --workspace {{args}}
    {{docker_run}} sh tests/ci_gate_test.sh

# Format check + clippy inside Docker.
lint: build
    {{docker_run}} sh -c "cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings"
