use crate::trust::{Book, Vault};
use ring::digest::{Context, SHA256};
use serde::{Deserialize, Serialize};
use std::{
    fs::File,
    io::{self, Error, ErrorKind, Read},
    path::{Path, PathBuf},
};
use tempfile::NamedTempFile;
pub(crate) fn safe_name(name: &str) -> bool {
    let stem = name
        .split('.')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_uppercase();
    !name.is_empty()
        && !name.contains(['/', '\\'])
        && !name.starts_with('.')
        && !name.ends_with([' ', '.'])
        && !name.contains([':', '*', '?', '"', '<', '>', '|'])
        && !name.chars().any(char::is_control)
        && !matches!(stem.as_str(), "NUL" | "CON" | "PRN" | "AUX")
        && !((stem.starts_with("COM") || stem.starts_with("LPT")) && stem.len() == 4)
}

pub(crate) fn publish(
    mut file: NamedTempFile,
    inbox: &Path,
    name: &str,
    mut prepare: impl FnMut(&Path) -> io::Result<()>,
) -> io::Result<PathBuf> {
    for n in 0..1000 {
        let path = if n == 0 {
            inbox.join(name)
        } else {
            inbox.join(format!("{n} - {name}"))
        };
        if path.try_exists()? {
            continue;
        }
        prepare(&path)?;
        match file.persist_noclobber(&path) {
            Ok(_) => return Ok(path),
            Err(e) if e.error.kind() == ErrorKind::AlreadyExists => file = e.file,
            Err(e) => return Err(e.error),
        }
    }
    Err(Error::new(
        ErrorKind::AlreadyExists,
        "Too many files with this name",
    ))
}

// The encrypted book records the intended destination before the exclusive
// rename. On restart only a file with the verified hash earns a receipt.
#[derive(Clone, Serialize, Deserialize)]
pub(crate) struct Publishing {
    pub peer: String,
    pub transfer: String,
    pub name: String,
    pub digest: String,
}

impl Book {
    pub(crate) fn recover(&mut self, inbox: &Path, vault: &Vault) -> io::Result<()> {
        let Some(entry) = self.publishing.take() else {
            return Ok(());
        };
        let path = inbox.join(&entry.name);
        if safe_name(&entry.name) && path.try_exists()? && path.symlink_metadata()?.is_file() {
            let mut digest = Context::new(&SHA256);
            let mut file = File::open(path)?;
            let mut buffer = [0; 32 * 1024];
            loop {
                let n = file.read(&mut buffer)?;
                if n == 0 {
                    break;
                }
                digest.update(&buffer[..n]);
            }
            if crate::transfer::hex(digest) == entry.digest {
                self.record(&entry.peer, &entry.transfer);
            }
        }
        vault.save(self)
    }

    pub(crate) fn record(&mut self, id: &str, transfer: &str) {
        if let Some(peer) = self.peers.get_mut(id) {
            peer.receipts.insert(0, transfer.to_owned());
            peer.receipts.truncate(256);
        }
    }
}
