//! The node's own request_id pairing for CONTINUOUS mode. In ONCE mode
//! pipeline_scheduler_step pairs the inputs; in CONTINUOUS it does not
//! (pipeline_scheduler doc/contract.md 5.3 rule 5), so [`Pairer`] does.
//!
//! It keeps inputs only between a CONTINUOUS start and its stop (inputs
//! arriving during a ONCE must not be paired again later), clears on stop
//! and on a new start, and keeps at most `capacity` request_ids per port
//! (`scheduler.input_buffer`, the package's meaning): when a port is full
//! its oldest request_id is dropped. The same port getting the same
//! request_id again replaces the older input. Both are reported as
//! [`PairEvent`]s for the node to log.

use std::collections::VecDeque;
use std::num::NonZeroUsize;

use crate::convert::InputPort;

/// Something the node should warn about.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PairEvent {
    /// Same port, same request_id again: the new input replaced the old.
    Replaced { side: InputPort, request_id: String },
    /// The port already kept `capacity` request_ids: its oldest was dropped.
    Evicted { side: InputPort, request_id: String },
}

/// What [`Pairer::push`] did with an input.
#[derive(Debug, PartialEq)]
pub enum Push<T> {
    /// Not running (no CONTINUOUS): not kept.
    Ignored,
    /// Kept until the other port's input of the same request_id arrives.
    Waiting { events: Vec<PairEvent> },
    /// Both inputs of `request_id` are here (and no longer kept).
    Ready {
        request_id: String,
        target: T,
        reference: T,
        events: Vec<PairEvent>,
    },
}

/// Pairs target and reference inputs by request_id (CONTINUOUS mode).
#[derive(Debug)]
pub struct Pairer<T> {
    capacity: NonZeroUsize,
    running: bool,
    /// Per port, (request_id, input), oldest first.
    target: VecDeque<(String, T)>,
    reference: VecDeque<(String, T)>,
}

impl<T> Pairer<T> {
    /// Idle (not accepting); keeps at most `capacity` request_ids per port.
    pub fn new(capacity: NonZeroUsize) -> Self {
        Self {
            capacity,
            running: false,
            target: VecDeque::new(),
            reference: VecDeque::new(),
        }
    }

    /// CONTINUOUS started: accept inputs from now on. Clears the buffers
    /// (a new start also clears what an earlier run left).
    pub fn start(&mut self) {
        self.clear();
        self.running = true;
    }

    /// CONTINUOUS stopped: accept nothing until the next start; clears.
    pub fn stop(&mut self) {
        self.clear();
        self.running = false;
    }

    pub fn is_running(&self) -> bool {
        self.running
    }

    /// One input from port `side`. While idle: [`Push::Ignored`]. Otherwise
    /// kept until the other port's input with the same request_id arrives.
    pub fn push(&mut self, side: InputPort, request_id: &str, msg: T) -> Push<T> {
        if !self.running {
            return Push::Ignored;
        }
        let capacity = self.capacity.get();
        let (own, other) = match &side {
            InputPort::Target => (&mut self.target, &mut self.reference),
            InputPort::Reference => (&mut self.reference, &mut self.target),
        };
        if let Some(i) = other.iter().position(|(id, _)| id == request_id) {
            let (_, partner) = other.remove(i).expect("index from position");
            let (target, reference) = match &side {
                InputPort::Target => (msg, partner),
                InputPort::Reference => (partner, msg),
            };
            return Push::Ready {
                request_id: request_id.to_string(),
                target,
                reference,
                events: Vec::new(),
            };
        }
        let mut events = Vec::new();
        if let Some(slot) = own.iter_mut().find(|(id, _)| id == request_id) {
            slot.1 = msg;
            events.push(PairEvent::Replaced {
                side,
                request_id: request_id.to_string(),
            });
            return Push::Waiting { events };
        }
        if own.len() >= capacity {
            if let Some((oldest, _)) = own.pop_front() {
                events.push(PairEvent::Evicted {
                    side,
                    request_id: oldest,
                });
            }
        }
        own.push_back((request_id.to_string(), msg));
        Push::Waiting { events }
    }

    fn clear(&mut self) {
        self.target.clear();
        self.reference.clear();
    }
}
