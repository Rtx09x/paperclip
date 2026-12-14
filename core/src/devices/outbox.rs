//! Desktop file paths can survive a relaunch. Keep the original recipient
//! and transfer ID until delivery is confirmed or the sender clears the item.
//! Mobile clients retain ownership of their provider grants and staging files.
use super::{Devices, disconnected, invalid, random, safe_name};
use crate::transfer::Offer;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde::{Deserialize, Serialize};
use std::{
    fs::File,
    io,
    path::{Path, PathBuf},
    sync::Arc,
    time::SystemTime,
};

#[derive(Clone, Deserialize, Serialize)]
pub(crate) struct Pending {
    pub peer: String,
    pub name: String,
    path: PathBuf,
    size: u64,
    modified: SystemTime,
}

impl Devices {
    pub fn enqueue(&self, id: &str, path: &Path) -> io::Result<String> {
        let name = path
            .file_name()
            .and_then(|v| v.to_str())
            .filter(|v| safe_name(v))
            .ok_or_else(invalid)?;
        let path = path.canonicalize()?;
        let meta = path.metadata()?;
        if !meta.is_file() {
            return Err(invalid());
        }
        let transfer = B64.encode(random::<16>()?);
        Offer::new(&transfer, name, meta.len())?;
        let item = Pending {
            peer: id.to_owned(),
            name: name.to_owned(),
            path,
            size: meta.len(),
            modified: meta.modified()?,
        };
        let mut state = self.state();
        if state.stopped || !state.book.peers.contains_key(id) {
            return Err(disconnected());
        }
        if state.book.pending.len() >= 128 {
            return Err(io::Error::other("Clear an unfinished transfer first."));
        }
        let mut book = state.book.clone();
        book.pending.insert(transfer.clone(), item);
        self.vault.save(&book)?;
        state.book = book;
        Ok(transfer)
    }

    pub fn retry(self: &Arc<Self>, transfer: &str) -> io::Result<()> {
        let item = {
            let mut state = self.state();
            let item = state
                .book
                .pending
                .get(transfer)
                .cloned()
                .ok_or_else(disconnected)?;
            if state.stopped || !state.sending.insert(transfer.to_owned()) {
                return Err(disconnected());
            }
            item
        };
        let result = (|| {
            let file = File::open(&item.path)?;
            let meta = file.metadata()?;
            if !meta.is_file() || meta.len() != item.size || meta.modified()? != item.modified {
                return Err(io::Error::other(
                    "The original file changed. Clear this transfer and select it again.",
                ));
            }
            self.send_file(&item.peer, transfer, &item.name, file)
        })();
        let mut state = self.state();
        state.sending.remove(transfer);
        if !state.stopped
            && (result.is_ok()
                || result
                    .as_ref()
                    .is_err_and(|err| err.kind() == io::ErrorKind::Interrupted))
        {
            let mut book = state.book.clone();
            book.pending.remove(transfer);
            self.vault.save(&book)?;
            state.book = book;
        }
        result
    }

    pub fn discard(&self, transfer: &str) -> io::Result<()> {
        let mut state = self.state();
        if state.stopped || state.sending.contains(transfer) {
            return Err(disconnected());
        }
        let mut book = state.book.clone();
        book.pending.remove(transfer).ok_or_else(disconnected)?;
        self.vault.save(&book)?;
        state.book = book;
        Ok(())
    }
}
