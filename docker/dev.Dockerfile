# Interim dev image until the ros_node-rs#1 template provides the real one.
FROM rust:1-bookworm
RUN rustup component add clippy rustfmt
