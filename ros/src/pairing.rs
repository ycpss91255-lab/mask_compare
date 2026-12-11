use std::collections::VecDeque;
use std::num::NonZeroUsize;

use crate::convert::InputPort;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PairEvent {
    Replaced { side: InputPort, request_id: String },
    Evicted { side: InputPort, request_id: String },
}

#[derive(Debug, PartialEq)]
pub enum Push<T> {
    Ignored,
    Waiting {
        events: Vec<PairEvent>,
    },
    Ready {
        request_id: String,
        target: T,
        reference: T,
        events: Vec<PairEvent>,
    },
}

#[derive(Debug)]
pub struct Pairer<T> {
    capacity: NonZeroUsize,
    running: bool,
    target: VecDeque<(String, T)>,
    reference: VecDeque<(String, T)>,
}

impl<T> Pairer<T> {
    pub fn new(capacity: NonZeroUsize) -> Self {
        Self {
            capacity,
            running: false,
            target: VecDeque::new(),
            reference: VecDeque::new(),
        }
    }

    pub fn start(&mut self) {
        self.clear();
        self.running = true;
    }

    pub fn stop(&mut self) {
        self.clear();
        self.running = false;
    }

    pub fn is_running(&self) -> bool {
        self.running
    }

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
