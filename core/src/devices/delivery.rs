use super::{Devices, Progress, disconnected, invalid, random, safe_name};
use crate::{inbox::publish, pcl1::Session, transfer::Offer};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use ring::digest::{Context, SHA256};
use std::{
    fs::File,
    io::{self, Error, ErrorKind, Read, Seek, Write},
    path::Path,
    sync::Arc,
    thread,
    time::{Duration, Instant},
};
use tempfile::NamedTempFile;

pub(super) struct Partial {
    pub(super) peer: String,
    offer: Offer,
    file: NamedTempFile,
    pub(super) created: Instant,
}

impl Partial {
    pub(super) fn live(&self) -> bool {
        self.created.elapsed() < Duration::from_secs(60)
    }
}

fn interrupted(err: &Error) -> bool {
    matches!(
        err.kind(),
        ErrorKind::ConnectionAborted
            | ErrorKind::ConnectionReset
            | ErrorKind::BrokenPipe
            | ErrorKind::UnexpectedEof
            | ErrorKind::TimedOut
            | ErrorKind::WouldBlock
    )
}

impl Devices {
    pub fn send(self: &Arc<Self>, id: &str, path: &Path) -> io::Result<()> {
        let name = path
            .file_name()
            .and_then(|v| v.to_str())
            .ok_or_else(invalid)?;
        self.send_file(id, &B64.encode(random::<16>()?), name, File::open(path)?)
    }

    pub(super) fn send_file(
        self: &Arc<Self>,
        id: &str,
        transfer: &str,
        name: &str,
        mut file: File,
    ) -> io::Result<()> {
        let peer = self
            .state()
            .book
            .peers
            .get(id)
            .cloned()
            .ok_or_else(disconnected)?;
        let meta = file.metadata()?;
        if !meta.is_file() {
            return Err(invalid());
        }
        if !safe_name(name) {
            return Err(Error::new(
                ErrorKind::InvalidInput,
                "Choose a file name supported on the receiving device",
            ));
        }
        let offer = Offer::new(transfer, name, meta.len())?;
        for attempt in 0..=1 {
            if attempt > 0 {
                thread::sleep(Duration::from_millis(350));
                let current = file.metadata()?;
                if current.len() != meta.len() || current.modified()? != meta.modified()? {
                    return Err(invalid());
                }
                file.rewind()?;
            }
            self.ensure_trusted(id)?;
            let (lease, mut link) = self.open_peer(id, &peer)?;
            {
                let mut state = self.state();
                if state.stopped || !state.book.peers.contains_key(id) {
                    return Err(disconnected());
                }
                state.outgoing.push(Progress {
                    number: lease.number,
                    id: offer.id().into(),
                    peer: peer.name.clone(),
                    name: name.into(),
                    size: meta.len(),
                    sent: 0,
                    canceled: false,
                });
            }
            let result = offer.send_reporting(&mut link, &mut file, |sent| {
                if let Some(p) = self
                    .state()
                    .outgoing
                    .iter_mut()
                    .find(|p| p.number == lease.number)
                {
                    p.sent = sent;
                }
            });
            if result.is_ok() {
                return result;
            }
            let canceled = self
                .state()
                .outgoing
                .iter()
                .any(|p| p.number == lease.number && p.canceled);
            if canceled {
                return Err(Error::new(ErrorKind::Interrupted, "Transfer canceled"));
            }
            if attempt != 0 || !result.as_ref().is_err_and(interrupted) {
                return result;
            }
        }
        unreachable!()
    }

    fn ensure_trusted(&self, id: &str) -> io::Result<()> {
        let state = self.state();
        if state.stopped || !state.book.peers.contains_key(id) {
            return Err(disconnected());
        }
        Ok(())
    }

    pub fn cancel(&self, transfer: &str) -> io::Result<()> {
        let mut state = self.state();
        let item = state
            .outgoing
            .iter_mut()
            .find(|p| p.id == transfer)
            .ok_or_else(disconnected)?;
        item.canceled = true;
        let number = item.number;
        let (_, _, stream) = state
            .sockets
            .iter()
            .find(|s| s.0 == number)
            .ok_or_else(disconnected)?;
        stream.shutdown(std::net::Shutdown::Both)
    }

    pub(super) fn receive_file<S: Read + Write>(
        self: &Arc<Self>,
        link: &mut Session<S>,
        id: &str,
        offer: &Offer,
    ) -> io::Result<()> {
        let prior = {
            let mut state = self.state();
            state.partials.retain(Partial::live);
            let pos = state
                .partials
                .iter()
                .position(|p| p.peer == id && p.offer == *offer);
            pos.map(|i| state.partials.swap_remove(i).file)
        };
        let mut file = match prior {
            Some(file) => file,
            None => NamedTempFile::new_in(&self.inbox)?,
        };
        let mut digest = Context::new(&SHA256);
        file.rewind()?;
        let mut buf = [0; 32 * 1024];
        loop {
            let read = file.read(&mut buf)?;
            if read == 0 {
                break;
            }
            digest.update(&buf[..read]);
        }
        let offset = file.stream_position()?;
        let writer = file.as_file().try_clone()?;
        let mut staging = Some(file);
        let result = offer.receive_from(link, writer, offset, digest, |writer, hash| {
            drop(writer);
            self.commit(id, offer, hash, staging.take().expect("single commit"))
        });
        if result.as_ref().is_err_and(interrupted)
            && let Some(file) = staging
        {
            let mut state = self.state();
            if !state.stopped
                && state
                    .book
                    .peers
                    .get(id)
                    .is_some_and(|peer| !peer.block_files)
            {
                state.partials.retain(|p| p.peer != id);
                if state.partials.len() == 8 {
                    state.partials.remove(0);
                }
                self.schedule_cleanup(&mut state);
                state.partials.push(Partial {
                    peer: id.into(),
                    offer: offer.clone(),
                    file,
                    created: Instant::now(),
                });
            }
        }
        result
    }

    pub fn receive_files(&self, id: &str, enabled: bool) -> io::Result<()> {
        let mut state = self.state();
        if state.stopped {
            return Err(disconnected());
        }
        let mut book = state.book.clone();
        let peer = book.peers.get_mut(id).ok_or_else(disconnected)?;
        peer.block_files = !enabled;
        self.vault.save(&book)?;
        state.book = book;
        if !enabled {
            state.partials.retain(|part| part.peer != id);
        }
        Ok(())
    }

    pub(super) fn commit(
        &self,
        id: &str,
        offer: &Offer,
        digest: String,
        file: NamedTempFile,
    ) -> io::Result<()> {
        file.as_file().sync_all()?;
        let mut state = self.state();
        if state.stopped {
            return Err(disconnected());
        }
        let mut book = state.book.clone();
        let peer = book.peers.get_mut(id).ok_or_else(disconnected)?;
        if peer.receipts.iter().any(|r| r == offer.id()) {
            return Ok(());
        }
        if peer.block_files {
            return Err(disconnected());
        }
        let sender = peer.name.clone();
        let path = publish(file, &self.inbox, offer.name(), |path| {
            book.publishing = Some(crate::inbox::Publishing {
                peer: id.to_owned(),
                transfer: offer.id().into(),
                name: path
                    .file_name()
                    .and_then(|name| name.to_str())
                    .ok_or_else(invalid)?
                    .into(),
                digest: digest.clone(),
            });
            self.vault.save(&book)
        })?;
        book.publishing = None;
        book.record(id, offer.id());
        state.notice = format!(
            "Received {} from {}",
            path.file_name().unwrap().to_string_lossy(),
            sender
        );
        state.book = book;
        self.vault.save(&state.book)
    }
}
