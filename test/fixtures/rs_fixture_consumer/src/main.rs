use ros_env::rs_fixture_msgs::msg::Ping;

fn main() {
    let ping = Ping {
        seq: 42,
        text: "pong".to_string(),
    };
    println!("seq={} text={}", ping.seq, ping.text);
}
