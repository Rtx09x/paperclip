//! A deliberate text share creates one temporary item per peer. Native
//! clients must explicitly request it. Status never contains the text.
use super::{Devices, disconnected, invalid, random};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde_json::json;
use std::{
    io,
    sync::Arc,
    time::{Duration, Instant},
};

pub(super) struct Handoff {
    pub token: String,
    text: String,
    expires: Instant,
}
impl Handoff {
    pub fn live(&self) -> bool {
        Instant::now() < self.expires
    }
}

fn validate(text: &str) -> io::Result<()> {
    if text.trim().is_empty() || text.len() > 64 * 1024 || text.contains('\0') {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "Choose up to 64 KB of plain text.",
        ));
    }
    Ok(())
}

impl Devices {
    // A single sleeping worker exists only while there's something to
    // expire, including when the Mac settings view has been closed.
    pub(super) fn schedule_cleanup(self: &Arc<Self>, state: &mut super::State) {
        if let Some(worker) = &state.cleanup {
            worker.unpark();
            return;
        }
        let weak = Arc::downgrade(self);
        let worker = std::thread::spawn(move || {
            loop {
                let next = {
                    let Some(node) = weak.upgrade() else {
                        return;
                    };
                    let mut state = node.state();
                    state.handoffs.retain(|_, item| item.live());
                    state.partials.retain(super::Partial::live);
                    let next = state
                        .handoffs
                        .values()
                        .map(|item| item.expires)
                        .chain(
                            state
                                .partials
                                .iter()
                                .map(|item| item.created + Duration::from_secs(60)),
                        )
                        .min();
                    let Some(next) = next else {
                        state.cleanup = None;
                        return;
                    };
                    next
                };
                std::thread::park_timeout(next.saturating_duration_since(Instant::now()));
            }
        });
        state.cleanup = Some(worker.thread().clone());
    }

    pub fn share_text(self: &Arc<Self>, id: &str, text: &str) -> io::Result<()> {
        validate(text)?;
        let peer = self
            .state()
            .book
            .peers
            .get(id)
            .cloned()
            .ok_or_else(disconnected)?;
        let (_lease, mut link) = self.open_peer(id, &peer)?;
        link.send(&json!({"type":"shareText","text":text}))?;
        if link.receive()?["type"] != "textAvailable" {
            return Err(invalid());
        }
        Ok(())
    }

    pub(super) fn store_text(self: &Arc<Self>, id: &str, text: &str) -> io::Result<()> {
        validate(text)?;
        let mut state = self.state();
        if state.stopped || !state.book.peers.contains_key(id) {
            return Err(disconnected());
        }
        self.schedule_cleanup(&mut state);
        state.handoffs.insert(
            id.into(),
            Handoff {
                token: B64.encode(random::<16>()?),
                text: text.into(),
                expires: Instant::now() + Duration::from_secs(120),
            },
        );
        Ok(())
    }

    pub fn take_text(&self, id: &str, token: &str) -> io::Result<String> {
        let mut state = self.state();
        if state
            .handoffs
            .get(id)
            .is_some_and(|item| item.token == token && item.live())
        {
            return Ok(state.handoffs.remove(id).unwrap().text);
        }
        Err(io::Error::other("This text has expired or been replaced."))
    }
}
