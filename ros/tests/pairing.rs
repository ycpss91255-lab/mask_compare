use std::num::NonZeroUsize;

use mask_compare_ros::convert::InputPort;
use mask_compare_ros::pairing::{PairEvent, Pairer, Push};

use InputPort::{Reference, Target};

fn pairer(capacity: usize) -> Pairer<&'static str> {
    let mut p = Pairer::new(NonZeroUsize::new(capacity).unwrap());
    p.start();
    p
}

fn waiting() -> Push<&'static str> {
    Push::Waiting { events: vec![] }
}

fn ready(id: &str, target: &'static str, reference: &'static str) -> Push<&'static str> {
    Push::Ready {
        request_id: id.to_string(),
        target,
        reference,
        events: vec![],
    }
}

fn replaced(side: InputPort, id: &str) -> PairEvent {
    PairEvent::Replaced {
        side,
        request_id: id.to_string(),
    }
}

fn evicted(side: InputPort, id: &str) -> PairEvent {
    PairEvent::Evicted {
        side,
        request_id: id.to_string(),
    }
}

#[test]
fn a_new_pairer_is_idle_and_ignores_input() {
    let mut p: Pairer<&str> = Pairer::new(NonZeroUsize::new(4).unwrap());
    assert!(!p.is_running());
    assert_eq!(p.push(Target, "r1", "t1"), Push::Ignored);
    assert_eq!(p.push(Reference, "r1", "b1"), Push::Ignored);
}

#[test]
fn input_received_while_idle_is_not_kept() {
    let mut p: Pairer<&str> = Pairer::new(NonZeroUsize::new(4).unwrap());
    assert_eq!(p.push(Target, "r1", "t1"), Push::Ignored);
    p.start();
    assert!(p.is_running());
    assert_eq!(p.push(Reference, "r1", "b1"), waiting());
}

#[test]
fn after_stop_input_is_ignored_again() {
    let mut p = pairer(4);
    p.stop();
    assert!(!p.is_running());
    assert_eq!(p.push(Target, "r1", "t1"), Push::Ignored);
}

#[test]
fn target_then_reference_is_ready() {
    let mut p = pairer(4);
    assert_eq!(p.push(Target, "r1", "t1"), waiting());
    assert_eq!(p.push(Reference, "r1", "b1"), ready("r1", "t1", "b1"));
}

#[test]
fn reference_then_target_is_ready_with_target_and_reference_in_place() {
    let mut p = pairer(4);
    assert_eq!(p.push(Reference, "r1", "b1"), waiting());
    assert_eq!(p.push(Target, "r1", "t1"), ready("r1", "t1", "b1"));
}

#[test]
fn interleaved_requests_pair_by_request_id() {
    let mut p = pairer(4);
    assert_eq!(p.push(Target, "r1", "t1"), waiting());
    assert_eq!(p.push(Target, "r2", "t2"), waiting());
    assert_eq!(p.push(Reference, "r2", "b2"), ready("r2", "t2", "b2"));
    assert_eq!(p.push(Reference, "r1", "b1"), ready("r1", "t1", "b1"));
}

#[test]
fn a_ready_pair_is_removed() {
    let mut p = pairer(4);
    p.push(Target, "r1", "t1");
    assert_eq!(p.push(Reference, "r1", "b1"), ready("r1", "t1", "b1"));
    assert_eq!(p.push(Reference, "r1", "b1 again"), waiting());
}

#[test]
fn the_same_port_and_request_id_again_replaces_the_old_input() {
    let mut p = pairer(4);
    assert_eq!(p.push(Target, "r1", "old"), waiting());
    assert_eq!(
        p.push(Target, "r1", "new"),
        Push::Waiting {
            events: vec![replaced(Target, "r1")]
        }
    );
    assert_eq!(p.push(Reference, "r1", "b1"), ready("r1", "new", "b1"));
}

#[test]
fn a_replacement_on_the_reference_side_names_the_reference() {
    let mut p = pairer(4);
    p.push(Reference, "r9", "old");
    assert_eq!(
        p.push(Reference, "r9", "new"),
        Push::Waiting {
            events: vec![replaced(Reference, "r9")]
        }
    );
}

#[test]
fn a_full_port_drops_its_oldest_request_id() {
    let mut p = pairer(2);
    assert_eq!(p.push(Target, "r1", "t1"), waiting());
    assert_eq!(p.push(Target, "r2", "t2"), waiting());
    assert_eq!(
        p.push(Target, "r3", "t3"),
        Push::Waiting {
            events: vec![evicted(Target, "r1")]
        }
    );
    assert_eq!(p.push(Reference, "r1", "b1"), waiting());
    assert_eq!(p.push(Reference, "r2", "b2"), ready("r2", "t2", "b2"));
    assert_eq!(p.push(Reference, "r3", "b3"), ready("r3", "t3", "b3"));
}

#[test]
fn each_port_counts_its_own_request_ids() {
    let mut p = pairer(2);
    p.push(Target, "a1", "t");
    p.push(Target, "a2", "t");
    assert_eq!(p.push(Reference, "b1", "b"), waiting());
    assert_eq!(p.push(Reference, "b2", "b"), waiting());
    assert_eq!(p.push(Reference, "a1", "b"), ready("a1", "t", "b"));
    assert_eq!(p.push(Target, "b1", "t"), ready("b1", "t", "b"));
}

#[test]
fn a_replacement_does_not_count_as_a_new_request_id() {
    let mut p = pairer(2);
    p.push(Target, "r1", "t1");
    p.push(Target, "r2", "t2");
    assert_eq!(
        p.push(Target, "r2", "t2 new"),
        Push::Waiting {
            events: vec![replaced(Target, "r2")]
        }
    );
    assert_eq!(p.push(Reference, "r1", "b1"), ready("r1", "t1", "b1"));
    assert_eq!(p.push(Reference, "r2", "b2"), ready("r2", "t2 new", "b2"));
}

#[test]
fn capacity_one_keeps_only_the_latest_request_id_per_port() {
    let mut p = pairer(1);
    p.push(Target, "r1", "t1");
    assert_eq!(
        p.push(Target, "r2", "t2"),
        Push::Waiting {
            events: vec![evicted(Target, "r1")]
        }
    );
    assert_eq!(p.push(Reference, "r2", "b2"), ready("r2", "t2", "b2"));
}

#[test]
fn stop_clears_so_a_half_pair_never_pairs_in_the_next_run() {
    let mut p = pairer(4);
    p.push(Target, "r1", "t1");
    p.stop();
    p.start();
    assert_eq!(p.push(Reference, "r1", "b1"), waiting());
}

#[test]
fn a_new_start_without_stop_also_clears() {
    let mut p = pairer(4);
    p.push(Target, "r1", "t1");
    p.start();
    assert!(p.is_running());
    assert_eq!(p.push(Reference, "r1", "b1"), waiting());
}
