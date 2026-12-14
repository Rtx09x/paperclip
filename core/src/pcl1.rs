//! Existing PaperClip LAN protocol. Each direction has an independent sequence.
//! A partial read or write invalidates the stream, including its counters.
use ring::{
    aead, hkdf,
    rand::{SecureRandom, SystemRandom},
};
use serde_json::{Value, json};
use std::io::{self, Error, ErrorKind, Read, Write};

const MAX_RECORD: usize = 512 * 1024;
const TAG: usize = 16;
pub const CHUNK_SIZE: usize = 480 * 1024;

fn invalid(reason: &'static str) -> Error {
    Error::new(ErrorKind::InvalidData, reason)
}

struct Sequence(u64);
impl aead::NonceSequence for Sequence {
    fn advance(&mut self) -> Result<aead::Nonce, ring::error::Unspecified> {
        let counter = self.0;
        self.0 = counter.checked_add(1).ok_or(ring::error::Unspecified)?;
        let mut bytes = [0; 12];
        bytes[4..].copy_from_slice(&counter.to_be_bytes());
        Ok(aead::Nonce::assume_unique_for_key(bytes))
    }
}

pub struct Session<S> {
    stream: S,
    sender: aead::SealingKey<Sequence>,
    receiver: aead::OpeningKey<Sequence>,
    failed: bool,
    peer_name: String,
}

impl<S: Read + Write> Session<S> {
    /// The caller owns connection deadlines and credential storage.
    pub fn connect(mut stream: S, secret: &[u8; 32], name: &str) -> io::Result<Self> {
        let mut random = [0; 64];
        SystemRandom::new()
            .fill(&mut random[..32])
            .map_err(|_| Error::other("random generator unavailable"))?;
        stream.write_all(b"PCL1")?;
        stream.write_all(&random[..32])?;
        stream.flush()?;
        stream.read_exact(&mut random[32..])?;
        let mut session = Self::new(stream, secret, &random, true)?;
        session.send(&json!({"type":"hello","name":name}))?;
        session.read_hello()?;
        Ok(session)
    }

    pub fn accept(mut stream: S, secret: &[u8; 32], name: &str) -> io::Result<Self> {
        let mut magic = [0; 4];
        stream.read_exact(&mut magic)?;
        if &magic != b"PCL1" {
            return Err(invalid("invalid protocol"));
        }
        let mut random = [0; 64];
        stream.read_exact(&mut random[..32])?;
        SystemRandom::new()
            .fill(&mut random[32..])
            .map_err(|_| Error::other("random generator unavailable"))?;
        stream.write_all(&random[32..])?;
        stream.flush()?;
        let mut session = Self::new(stream, secret, &random, false)?;
        session.read_hello()?;
        session.send(&json!({"type":"hello","name":name}))?;
        Ok(session)
    }

    fn new(stream: S, secret: &[u8; 32], random: &[u8; 64], client: bool) -> io::Result<Self> {
        use aead::BoundKey;
        let prk = hkdf::Salt::new(hkdf::HKDF_SHA256, random).extract(secret);
        let key = |direction: &[u8]| -> io::Result<aead::UnboundKey> {
            let info = [b"PaperClip/PCL1/".as_slice(), direction];
            Ok(prk
                .expand(&info, &aead::AES_256_GCM)
                .map_err(|_| Error::other("key derivation failed"))?
                .into())
        };
        let (tx, rx) = if client {
            (b"c2s", b"s2c")
        } else {
            (b"s2c", b"c2s")
        };
        Ok(Self {
            stream,
            sender: aead::SealingKey::new(key(tx)?, Sequence(0)),
            receiver: aead::OpeningKey::new(key(rx)?, Sequence(0)),
            failed: false,
            peer_name: String::new(),
        })
    }

    fn read_hello(&mut self) -> io::Result<()> {
        let hello = self.receive()?;
        let name = hello["name"].as_str().unwrap_or_default();
        if hello["type"] != "hello"
            || name.trim().is_empty()
            || name.len() > 1024
            || hello.get("purpose").is_some()
        {
            return Err(invalid("invalid peer greeting"));
        }
        self.peer_name = name.to_owned();
        Ok(())
    }

    pub fn peer_name(&self) -> &str {
        &self.peer_name
    }

    pub fn send(&mut self, message: &Value) -> io::Result<()> {
        self.write_record(serde_json::to_vec(message)?)
    }
    pub fn send_chunk(&mut self, id: &str, offset: u64, data: &[u8]) -> io::Result<()> {
        if !(1..=128).contains(&id.len())
            || offset > i64::MAX as u64
            || !(1..=CHUNK_SIZE).contains(&data.len())
        {
            return Err(invalid("invalid outgoing chunk"));
        }
        let mut payload = Vec::with_capacity(10 + id.len() + data.len() + TAG);
        payload.extend_from_slice(&[0, id.len() as u8]);
        payload.extend_from_slice(&offset.to_be_bytes());
        payload.extend_from_slice(id.as_bytes());
        payload.extend_from_slice(data);
        self.write_record(payload)
    }
    fn write_record(&mut self, mut payload: Vec<u8>) -> io::Result<()> {
        if self.failed || !(1..=MAX_RECORD - TAG).contains(&payload.len()) {
            return Err(invalid("invalid session or record"));
        }
        self.failed = true;
        self.sender
            .seal_in_place_append_tag(aead::Aad::empty(), &mut payload)
            .map_err(|_| invalid("encryption failed"))?;
        self.stream
            .write_all(&(payload.len() as u32).to_be_bytes())?;
        self.stream.write_all(&payload)?;
        self.stream.flush()?;
        self.failed = false;
        Ok(())
    }
    pub fn read_record(&mut self) -> io::Result<Vec<u8>> {
        if self.failed {
            return Err(invalid("session closed"));
        }
        self.failed = true;
        let mut header = [0; 4];
        self.stream.read_exact(&mut header)?;
        let size = u32::from_be_bytes(header) as usize;
        if !(TAG + 1..=MAX_RECORD).contains(&size) {
            return Err(invalid("invalid record size"));
        }
        let mut bytes = vec![0; size];
        self.stream.read_exact(&mut bytes)?;
        self.receiver
            .open_in_place(aead::Aad::empty(), &mut bytes)
            .map_err(|_| invalid("record authentication failed"))?;
        bytes.truncate(size - TAG);
        self.failed = false;
        Ok(bytes)
    }
    pub fn receive(&mut self) -> io::Result<Value> {
        let data = self.read_record()?;
        let message: Value = serde_json::from_slice(&data)?;
        let kind = message["type"].as_str().unwrap_or_default();
        if kind.is_empty() || (kind == "hello" && !self.peer_name.is_empty()) {
            return Err(invalid("unexpected control message"));
        }
        Ok(message)
    }
}

/// Borrow the authenticated bytes until the receiver has finished its write.
pub fn chunk_data<'a>(record: &'a [u8], id: &str, offset: u64) -> io::Result<&'a [u8]> {
    if !(1..=128).contains(&id.len())
        || offset > i64::MAX as u64
        || record.len() <= 10 + id.len()
        || record.len() > 10 + id.len() + CHUNK_SIZE
        || record[..2] != [0, id.len() as u8]
        || record[2..10] != offset.to_be_bytes()
        || &record[10..10 + id.len()] != id.as_bytes()
    {
        return Err(invalid("unexpected file chunk"));
    }
    Ok(&record[10 + id.len()..])
}
