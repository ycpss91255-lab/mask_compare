// Test fixture: compiles only if Rust bindings for rs_fixture_msgs were
// generated and are visible to Cargo.
use ros_env::rs_fixture_msgs::msg::Ping;

fn main() {
    let ping = Ping {
        seq: 42,
        text: "pong".to_string(),
    };
    println!("seq={} text={}", ping.seq, ping.text);
}
