use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use ring::{
    aead,
    rand::{SecureRandom, SystemRandom},
};
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs,
    io::{self, Error, ErrorKind, Write},
    net::SocketAddrV4,
    path::PathBuf,
    time::{Duration, Instant},
};
use tempfile::NamedTempFile;

pub(crate) fn random<const N: usize>() -> io::Result<[u8; N]> {
    let mut bytes = [0; N];
    SystemRandom::new()
        .fill(&mut bytes)
        .map_err(|_| Error::other("Random generator unavailable"))?;
    Ok(bytes)
}

pub(crate) fn invalid() -> Error {
    Error::new(ErrorKind::InvalidData, "Invalid PaperClip device data")
}

#[derive(Clone, Serialize, Deserialize)]
pub(crate) struct Peer {
    pub name: String,
    pub addr: SocketAddrV4,
    pub key: [u8; 32],
    pub receipts: Vec<String>,
    #[serde(default)]
    pub block_files: bool,
}

#[derive(Default, Clone, Serialize, Deserialize)]
pub(crate) struct Book {
    pub port: u16,
    pub peers: BTreeMap<String, Peer>,
    #[serde(default)]
    pub publishing: Option<crate::inbox::Publishing>,
    #[serde(default)]
    pub pending: BTreeMap<String, crate::devices::outbox::Pending>,
}

pub(crate) struct Invitation {
    pub id: String,
    pub key: [u8; 32],
    pub expires: Instant,
}

impl Invitation {
    pub fn new() -> io::Result<Self> {
        Ok(Self {
            id: B64.encode(random::<16>()?),
            key: random()?,
            expires: Instant::now() + Duration::from_secs(180),
        })
    }
    pub fn code(&self, addr: SocketAddrV4) -> String {
        format!(
            "paperclip://files/{addr}/{}/{}",
            self.id,
            B64.encode(self.key)
        )
    }
    pub fn parse(code: &str) -> io::Result<(SocketAddrV4, String, [u8; 32])> {
        let mut parts = code
            .trim()
            .strip_prefix("paperclip://files/")
            .ok_or_else(invalid)?
            .split('/');
        let addr: SocketAddrV4 = parts
            .next()
            .ok_or_else(invalid)?
            .parse()
            .map_err(|_| invalid())?;
        let id = parts.next().ok_or_else(invalid)?;
        let key = parts.next().ok_or_else(invalid)?;
        if parts.next().is_some()
            || !(addr.ip().is_private() || addr.ip().is_link_local() || addr.ip().is_loopback())
            || addr.port() == 0
            || id.len() != 22
            || key.len() != 43
            || B64.decode(id).is_err()
        {
            return Err(invalid());
        }
        Ok((
            addr,
            id.to_owned(),
            B64.decode(key)
                .map_err(|_| invalid())?
                .try_into()
                .map_err(|_| invalid())?,
        ))
    }
}

// The device supplies a 256-bit wrapping key from its native credential store.
pub(crate) struct Vault {
    pub path: PathBuf,
    pub key: [u8; 32],
}
impl Vault {
    fn cipher(&self) -> io::Result<aead::LessSafeKey> {
        Ok(aead::LessSafeKey::new(
            aead::UnboundKey::new(&aead::AES_256_GCM, &self.key).map_err(|_| invalid())?,
        ))
    }
    pub fn load(&self) -> io::Result<Book> {
        let mut bytes = match fs::read(&self.path) {
            Ok(b) => b,
            Err(e) if e.kind() == ErrorKind::NotFound => return Ok(Book::default()),
            Err(e) => return Err(e),
        };
        let nonce = aead::Nonce::try_assume_unique_for_key(bytes.get(..12).ok_or_else(invalid)?)
            .map_err(|_| invalid())?;
        let plain = self
            .cipher()?
            .open_in_place(
                nonce,
                aead::Aad::from(b"PaperClip/devices/1"),
                &mut bytes[12..],
            )
            .map_err(|_| invalid())?;
        Ok(serde_json::from_slice(plain)?)
    }
    pub fn save(&self, book: &Book) -> io::Result<()> {
        let nonce = random::<12>()?;
        let mut data = serde_json::to_vec(book)?;
        self.cipher()?
            .seal_in_place_append_tag(
                aead::Nonce::assume_unique_for_key(nonce),
                aead::Aad::from(b"PaperClip/devices/1"),
                &mut data,
            )
            .map_err(|_| invalid())?;
        let mut file = NamedTempFile::new_in(self.path.parent().ok_or_else(invalid)?)?;
        file.write_all(&nonce)?;
        file.write_all(&data)?;
        file.as_file().sync_all()?;
        file.persist(&self.path)?;
        Ok(())
    }
}
