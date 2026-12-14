//! One negotiated binary transfer at a time. Paths and commit policy belong to
//! the receiving app. A sender retries the same immutable offer after reconnect.
use crate::pcl1::{CHUNK_SIZE, Session, chunk_data};
use ring::digest::{Context, SHA256};
use serde_json::{Value, json};
use std::io::{self, Error, ErrorKind, Read, Write};

fn invalid(reason: &'static str) -> Error {
    Error::new(ErrorKind::InvalidData, reason)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Offer {
    id: String,
    name: String,
    size: u64,
}

impl Offer {
    pub fn new(id: &str, name: &str, size: u64) -> io::Result<Self> {
        if !(1..=128).contains(&id.len())
            || name.trim().is_empty()
            || name.len() > 1024
            || name.contains(['/', '\\', '\0'])
            || matches!(name, "." | "..")
            || size > i64::MAX as u64
        {
            return Err(invalid("invalid file offer"));
        }
        Ok(Self {
            id: id.into(),
            name: name.into(),
            size,
        })
    }
    pub fn parse(message: &Value) -> io::Result<Self> {
        if message["type"] != "fileOffer" || message["binaryChunks"] != true {
            return Err(invalid("binary file offer required"));
        }
        Self::new(
            message["id"].as_str().unwrap_or_default(),
            message["name"].as_str().unwrap_or_default(),
            message["size"]
                .as_u64()
                .ok_or_else(|| invalid("missing size"))?,
        )
    }
    pub fn id(&self) -> &str {
        &self.id
    }
    pub fn name(&self) -> &str {
        &self.name
    }
    pub fn size(&self) -> u64 {
        self.size
    }

    pub fn send<S: Read + Write>(
        &self,
        link: &mut Session<S>,
        source: impl Read,
    ) -> io::Result<()> {
        self.send_reporting(link, source, |_| {})
    }

    pub(crate) fn send_reporting<S: Read + Write>(
        &self,
        link: &mut Session<S>,
        mut source: impl Read,
        mut progress: impl FnMut(u64),
    ) -> io::Result<()> {
        link.send(&json!({"type":"fileOffer","id":self.id,"name":self.name,"size":self.size,"binaryChunks":true}))?;
        let reply = link.receive()?;
        if reply["id"] != self.id {
            return Err(invalid("unexpected transfer ID"));
        }
        if reply["type"] == "fileComplete" {
            return Ok(());
        }
        if reply["type"] == "fileRejected" {
            return Err(Error::new(
                ErrorKind::PermissionDenied,
                "File receiving is off on the other device.",
            ));
        }
        if reply["type"] != "fileAccept" || reply["binaryChunks"] != true {
            return Err(invalid("receiver did not accept binary transfer"));
        }
        let resume = reply["offset"]
            .as_u64()
            .filter(|n| *n <= self.size)
            .ok_or_else(|| invalid("invalid resume position"))?;
        let mut digest = Context::new(&SHA256);
        let mut offset = 0;
        let mut buf = vec![0; CHUNK_SIZE];
        // Hash the receiver's existing prefix too, even when resuming mid-chunk.
        while offset < self.size {
            let end = if offset < resume { resume } else { self.size };
            let n = (end - offset).min(CHUNK_SIZE as u64) as usize;
            source.read_exact(&mut buf[..n])?;
            digest.update(&buf[..n]);
            if offset >= resume {
                link.send_chunk(&self.id, offset, &buf[..n])?
            }
            offset += n as u64;
            progress(offset);
        }
        if source.read(&mut buf[..1])? != 0 {
            return Err(invalid("source size changed"));
        }
        link.send(&json!({"type":"fileEnd","id":self.id,"sha256":hex(digest)}))?;
        let receipt = link.receive()?;
        if receipt["type"] != "fileComplete" || receipt["id"] != self.id {
            return Err(invalid("delivery unconfirmed"));
        }
        Ok(())
    }

    /// Write only to private staging storage. The callback publishes the verified
    /// result and records its identity before a receipt can leave this device.
    pub fn receive<S: Read + Write, W: Write>(
        &self,
        link: &mut Session<S>,
        staging: W,
        commit: impl FnOnce(W) -> io::Result<()>,
    ) -> io::Result<()> {
        self.receive_from(link, staging, 0, Context::new(&SHA256), |staging, _| {
            commit(staging)
        })
    }

    pub(crate) fn receive_from<S: Read + Write, W: Write>(
        &self,
        link: &mut Session<S>,
        mut staging: W,
        mut offset: u64,
        mut digest: Context,
        commit: impl FnOnce(W, String) -> io::Result<()>,
    ) -> io::Result<()> {
        if offset > self.size {
            return Err(invalid("invalid partial file"));
        }
        link.send(&json!({"type":"fileAccept","id":self.id,"offset":offset,"binaryChunks":true}))?;
        while offset < self.size {
            let record = link.read_record()?;
            let bytes = chunk_data(&record, &self.id, offset)?;
            if bytes.len() as u64 > self.size - offset {
                return Err(invalid("data exceeds offer"));
            }
            staging.write_all(bytes)?;
            digest.update(bytes);
            offset += bytes.len() as u64;
        }
        let end = link.receive()?;
        let verified = hex(digest);
        if end["type"] != "fileEnd" || end["id"] != self.id || end["sha256"] != verified {
            return Err(invalid("file verification failed"));
        }
        staging.flush()?;
        commit(staging, verified)?;
        link.send(&json!({"type":"fileComplete","id":self.id}))
    }
}

pub(crate) fn hex(digest: Context) -> String {
    use std::fmt::Write;
    let mut hash = String::with_capacity(64);
    for byte in digest.finish().as_ref() {
        write!(hash, "{byte:02x}").unwrap();
    }
    hash
}
