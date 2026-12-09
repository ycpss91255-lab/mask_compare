//! mask_compare #1, ROS layer, cycle 5: the node's own request_id pairing
//! for CONTINUOUS mode (in ONCE mode pipeline_scheduler_step pairs the
//! inputs; contract 5.3 rule 5: it does not pair in CONTINUOUS). Pure Rust,
//! generic over the message type, no rclrs.
//!
//! Interface under test (module `mask_compare_ros::pairing`):
//!
//! ```ignore
//! pub struct Pairer<T>;
//! impl<T> Pairer<T> {
//!     /// Idle (not accepting); keeps at most `capacity` request_ids per
//!     /// port (scheduler.input_buffer, the same meaning as the package's).
//!     pub fn new(capacity: NonZeroUsize) -> Self;
//!     /// CONTINUOUS started: accept inputs from now on. Clears the buffers
//!     /// (a new start also clears what an earlier run left).
//!     pub fn start(&mut self);
//!     /// CONTINUOUS stopped: accept nothing until the next start; clears.
//!     pub fn stop(&mut self);
//!     pub fn is_running(&self) -> bool;
//!     /// One input. While idle (no CONTINUOUS, e.g. during ONCE): Ignored and
//!     /// not kept. Otherwise kept until the other port's input with the same
//!     /// request_id arrives (-> Ready, both removed).
//!     pub fn push(&mut self, side: InputPort, request_id: &str, msg: T) -> Push<T>;
//! }
//! pub enum Push<T> {
//!     Ignored,
//!     Waiting { events: Vec<PairEvent> },
//!     Ready { request_id: String, target: T, reference: T, events: Vec<PairEvent> },
//! }   // Debug, PartialEq
//! pub enum PairEvent {
//!     /// Same port, same request_id again: the new input replaced the old.
//!     Replaced { side: InputPort, request_id: String },
//!     /// The port already kept `capacity` request_ids: its oldest was dropped.
//!     Evicted { side: InputPort, request_id: String },
//! }   // Debug, Clone, PartialEq
//! ```
//! The node logs a warning for every event.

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

// --- idle: no CONTINUOUS (before start, during ONCE, after stop) -----------------

#[test]
fn a_new_pairer_is_idle_and_ignores_input() {
    let mut p: Pairer<&str> = Pairer::new(NonZeroUsize::new(4).unwrap());
    assert!(!p.is_running());
    assert_eq!(p.push(Target, "r1", "t1"), Push::Ignored);
    assert_eq!(p.push(Reference, "r1", "b1"), Push::Ignored);
}

#[test]
fn input_received_while_idle_is_not_kept() {
    // The ONCE path already handles this request; the CONTINUOUS pairer must
    // not pair it later, or the request would be published twice.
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

// --- pairing ------------------------------------------------------------------------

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
    // The same request_id again starts a new wait; it does not pair with
    // the inputs already used.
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

// --- capacity: per port, scheduler.input_buffer request_ids -------------------------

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
    // The dropped half never pairs: its partner now only waits.
    assert_eq!(p.push(Reference, "r1", "b1"), waiting());
    // The kept ones still pair.
    assert_eq!(p.push(Reference, "r2", "b2"), ready("r2", "t2", "b2"));
    assert_eq!(p.push(Reference, "r3", "b3"), ready("r3", "t3", "b3"));
}

#[test]
fn each_port_counts_its_own_request_ids() {
    let mut p = pairer(2);
    p.push(Target, "a1", "t");
    p.push(Target, "a2", "t");
    // Two different request_ids on the reference port: no eviction on
    // either side (2 per port, not 2 in total).
    assert_eq!(p.push(Reference, "b1", "b"), waiting());
    assert_eq!(p.push(Reference, "b2", "b"), waiting());
    // a1 pairs at once, so the reference port's third request_id is never kept.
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
    // Both still kept: nothing was evicted.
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

// --- stop / new start clear the buffers --------------------------------------------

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
    // A CONTINUOUS replaced by another CONTINUOUS.
    let mut p = pairer(4);
    p.push(Target, "r1", "t1");
    p.start();
    assert!(p.is_running());
    assert_eq!(p.push(Reference, "r1", "b1"), waiting());
}
