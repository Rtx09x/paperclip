//! Explicit file and text shares. No notification, clipboard or call action is
//! accepted on this listener. Each pair has its own key and opaque routing ID.
mod delivery;
mod handoff;
pub(crate) mod outbox;
mod routes;
use crate::inbox::safe_name;
use crate::{
    pcl1::Session,
    transfer::Offer,
    trust::{Book, Invitation, Peer, Vault, invalid, random},
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use delivery::Partial;
use serde_json::{Value, json};
use std::{
    fs,
    io::{self, Error, ErrorKind, Read, Write},
    net::{Ipv4Addr, Shutdown, SocketAddrV4, TcpListener, TcpStream},
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard},
    thread,
    time::{Duration, Instant},
};

#[derive(serde::Serialize)]
struct Progress {
    number: u64,
    id: String,
    name: String,
    peer: String,
    size: u64,
    sent: u64,
    #[serde(skip)]
    canceled: bool,
}

struct State {
    book: Book,
    invite: Option<Invitation>,
    stopped: bool,
    next: u64,
    sockets: Vec<(u64, String, TcpStream)>,
    notice: String,
    outgoing: Vec<Progress>,
    partials: Vec<Partial>,
    cleanup: Option<thread::Thread>,
    sending: std::collections::HashSet<String>,
    handoffs: std::collections::HashMap<String, handoff::Handoff>,
}

pub struct Devices {
    name: String,
    address: SocketAddrV4,
    inbox: PathBuf,
    vault: Vault,
    state: Mutex<State>,
    workers: Mutex<Vec<thread::JoinHandle<()>>>,
}

fn disconnected() -> Error {
    Error::new(ErrorKind::NotConnected, "Device disconnected or removed")
}
fn configure(socket: &TcpStream) -> io::Result<()> {
    let timeout = Some(Duration::from_secs(12));
    socket.set_read_timeout(timeout)?;
    socket.set_write_timeout(timeout)?;
    socket.set_nodelay(true)
}

pub fn local_address() -> io::Result<Ipv4Addr> {
    let mut choices: Vec<_> = if_addrs::get_if_addrs()?
        .into_iter()
        .filter_map(|i| {
            if let std::net::IpAddr::V4(addr) = i.ip()
                && (addr.is_private() || addr.is_link_local())
            {
                return Some((
                    !matches!(i.name.as_str(), "en0" | "wlan0" | "Wi-Fi" | "Ethernet"),
                    addr.is_link_local(),
                    addr,
                ));
            }
            None
        })
        .collect();
    choices.sort();
    choices.first().map(|v| v.2).ok_or_else(|| {
        Error::new(
            ErrorKind::AddrNotAvailable,
            "Join a local Wi-Fi or Ethernet network",
        )
    })
}

impl Devices {
    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().expect("device state")
    }
    pub fn start(
        name: String,
        addr: Ipv4Addr,
        storage: &Path,
        inbox: PathBuf,
        key: [u8; 32],
    ) -> io::Result<Arc<Self>> {
        if name.trim().is_empty()
            || name.len() > 256
            || !(addr.is_private() || addr.is_link_local() || addr.is_loopback())
        {
            return Err(invalid());
        }
        fs::create_dir_all(storage)?;
        fs::create_dir_all(&inbox)?;
        let vault = Vault {
            path: storage.join("devices.pcd"),
            key,
        };
        let mut book = vault.load()?;
        book.recover(&inbox, &vault)?;
        let bind = if addr.is_loopback() {
            addr
        } else {
            Ipv4Addr::UNSPECIFIED
        };
        let listener = TcpListener::bind((bind, book.port))?;
        let address = SocketAddrV4::new(addr, listener.local_addr()?.port());
        if book.port == 0 {
            book.port = address.port();
            vault.save(&book)?
        }
        let node = Arc::new(Self {
            name,
            address,
            inbox,
            vault,
            workers: Mutex::new(Vec::new()),
            state: Mutex::new(State {
                book,
                invite: None,
                stopped: false,
                next: 0,
                sockets: vec![],
                notice: String::new(),
                outgoing: vec![],
                partials: vec![],
                cleanup: None,
                sending: Default::default(),
                handoffs: Default::default(),
            }),
        });
        let weak = Arc::downgrade(&node);
        let worker = thread::Builder::new()
            .name("PaperClip receive".into())
            .spawn(move || {
                for conn in listener.incoming() {
                    let (Some(node), Ok(mut conn)) = (weak.upgrade(), conn) else {
                        break;
                    };
                    if node.state().stopped {
                        break;
                    }
                    if ![conn.peer_addr(), conn.local_addr()].iter().all(
                        |a| matches!(a, Ok(std::net::SocketAddr::V4(v)) if routes::local(*v.ip())),
                    ) {
                        continue;
                    }
                    let Ok(lease) = node.register(&conn, String::new()) else {
                        continue;
                    };
                    thread::spawn(move || {
                        let _lease = lease;
                        let _ = node.receive(&mut conn, _lease.number);
                    });
                }
            })?;
        node.workers.lock().unwrap().push(worker);
        if let Ok(route) = node.listen_for_probes(bind) {
            node.workers.lock().unwrap().push(route);
        }
        Ok(node)
    }

    fn register(self: &Arc<Self>, socket: &TcpStream, id: String) -> io::Result<Lease> {
        configure(socket)?;
        let mut state = self.state();
        if state.stopped || state.sockets.len() >= 8 {
            return Err(disconnected());
        }
        state.next += 1;
        let number = state.next;
        state.sockets.push((number, id, socket.try_clone()?));
        Ok(Lease {
            node: self.clone(),
            number,
        })
    }

    pub fn stop(&self) {
        let mut state = self.state();
        if state.stopped {
            return;
        }
        state.stopped = true;
        if let Some(worker) = state.cleanup.take() {
            worker.unpark();
        }
        state.partials.clear();
        state.handoffs.clear();
        state.invite = None;
        for (_, _, stream) in &state.sockets {
            let _ = stream.shutdown(Shutdown::Both);
        }
        drop(state);
        // Wake the blocking accept without a background polling timer.
        let wake = SocketAddrV4::new(Ipv4Addr::LOCALHOST, self.address.port());
        let mut workers = self.workers.lock().unwrap();
        let tcp = TcpStream::connect_timeout(&wake.into(), Duration::from_millis(200)).is_ok();
        let udp = std::net::UdpSocket::bind((Ipv4Addr::LOCALHOST, 0))
            .and_then(|s| s.send_to(&[], wake))
            .is_ok();
        for (handle, woke) in workers.drain(..).zip([tcp, udp]) {
            if woke && handle.thread().id() != thread::current().id() {
                let _ = handle.join();
            }
        }
    }

    pub fn invite(&self) -> io::Result<String> {
        let mut state = self.state();
        if state.stopped {
            return Err(disconnected());
        }
        let invite = Invitation::new()?;
        let code = invite.code(self.current_address()?);
        state.invite = Some(invite);
        Ok(code)
    }
    pub fn cancel_invite(&self) {
        self.state().invite = None
    }

    pub fn snapshot(&self) -> Value {
        let mut state = self.state();
        state.handoffs.retain(|_, item| item.live());
        state.partials.retain(Partial::live);
        let peers: Vec<_> = state
            .book
            .peers
            .iter()
            .map(|(id, p)| json!({"id":id,"name":p.name,"receiveFiles":!p.block_files,"textToken":state.handoffs.get(id).map(|item|&item.token)}))
            .collect();
        let pending: Vec<_> = state
            .book
            .pending
            .iter()
            .filter(|(id, _)| !state.sending.contains(*id))
            .map(|(id, item)| json!({"id":id,"name":item.name,"peer":item.peer}))
            .collect();
        json!({"pending":pending,"outgoing":state.outgoing,"peers":peers,"notice":state.notice,"inviting":state.invite.as_ref().is_some_and(|t|t.expires>Instant::now())})
    }

    pub fn forget(&self, id: &str) -> io::Result<()> {
        let mut state = self.state();
        if state.stopped {
            return Err(disconnected());
        }
        let mut next = state.book.clone();
        next.pending.retain(|_, item| item.peer != id);
        if next.peers.remove(id).is_none() {
            return Err(disconnected());
        }
        self.vault.save(&next)?;
        state.book = next;
        state.handoffs.remove(id);
        state.partials.retain(|p| p.peer != id);
        for (_, peer, stream) in &state.sockets {
            if peer == id {
                let _ = stream.shutdown(Shutdown::Both);
            }
        }
        Ok(())
    }

    fn save_peer(&self, state: &mut State, id: String, peer: Peer) -> io::Result<()> {
        if state.stopped || state.book.peers.contains_key(&id) {
            return Err(disconnected());
        }
        let mut next = state.book.clone();
        next.peers.insert(id, peer);
        self.vault.save(&next)?;
        state.book = next;
        Ok(())
    }

    fn connect(
        self: &Arc<Self>,
        addr: SocketAddrV4,
        id: &str,
        key: &[u8; 32],
    ) -> io::Result<(Lease, Session<TcpStream>)> {
        let mut stream = TcpStream::connect_timeout(&addr.into(), Duration::from_secs(5))?;
        let lease = self.register(&stream, id.to_owned())?;
        stream.write_all(b"PCD1")?;
        stream.write_all(id.as_bytes())?;
        Ok((lease, Session::connect(stream, key, &self.name)?))
    }

    pub fn pair(self: &Arc<Self>, code: &str) -> io::Result<String> {
        let (addr, id, key) = Invitation::parse(code)?;
        if addr == self.current_address()? || self.state().book.peers.contains_key(&id) {
            return Err(invalid());
        }
        let (_lease, mut link) = self.connect(addr, &id, &key)?;
        link.send(&json!({"type":"pairFiles","port":self.address.port()}))?;
        let reply = link.receive()?;
        if reply["type"] != "filesPaired" {
            return Err(invalid());
        }
        let key = B64
            .decode(reply["key"].as_str().ok_or_else(invalid)?)
            .map_err(|_| invalid())?
            .try_into()
            .map_err(|_| invalid())?;
        let peer = Peer {
            name: link.peer_name().into(),
            addr,
            key,
            receipts: vec![],
            block_files: false,
        };
        self.save_peer(&mut self.state(), id.clone(), peer)?;
        Ok(id)
    }

    fn receive(self: &Arc<Self>, conn: &mut TcpStream, number: u64) -> io::Result<()> {
        let mut header = [0; 26];
        conn.read_exact(&mut header)?;
        if &header[..4] != b"PCD1" {
            return Err(invalid());
        }
        let id = std::str::from_utf8(&header[4..])
            .map_err(|_| invalid())?
            .to_owned();
        let (key, pairing) = {
            let mut state = self.state();
            state
                .sockets
                .iter_mut()
                .find(|v| v.0 == number)
                .ok_or_else(disconnected)?
                .1 = id.clone();
            if let Some(peer) = state.book.peers.get(&id) {
                (peer.key, false)
            } else {
                let ticket = state
                    .invite
                    .as_ref()
                    .filter(|t| t.id == id && t.expires > Instant::now())
                    .ok_or_else(disconnected)?;
                (ticket.key, true)
            }
        };
        let remote = conn.peer_addr()?;
        let mut link = Session::accept(conn, &key, &self.name)?;
        let first = link.receive()?;
        if pairing {
            let port = first["port"]
                .as_u64()
                .and_then(|n| u16::try_from(n).ok())
                .filter(|&n| n != 0)
                .ok_or_else(invalid)?;
            if first["type"] != "pairFiles" {
                return Err(invalid());
            }
            let std::net::SocketAddr::V4(mut addr) = remote else {
                return Err(invalid());
            };
            addr.set_port(port);
            let key = random::<32>()?;
            {
                let mut state = self.state();
                if !state
                    .invite
                    .as_ref()
                    .is_some_and(|t| t.id == id && t.expires > Instant::now())
                {
                    return Err(disconnected());
                }
                self.save_peer(
                    &mut state,
                    id,
                    Peer {
                        name: link.peer_name().into(),
                        addr,
                        key,
                        receipts: vec![],
                        block_files: false,
                    },
                )?;
                state.invite = None;
                state.notice = format!("Paired with {}", link.peer_name());
            }
            return link.send(&json!({"type":"filesPaired","key":B64.encode(key)}));
        }
        if let std::net::SocketAddr::V4(addr) = remote {
            self.remember_address(&id, *addr.ip())?;
        }
        if first["type"] == "shareText" {
            self.store_text(&id, first["text"].as_str().ok_or_else(invalid)?)?;
            return link.send(&json!({"type":"textAvailable"}));
        }
        let offer = Offer::parse(&first)?;
        if !safe_name(offer.name()) {
            return Err(invalid());
        }
        {
            let state = self.state();
            let peer = state.book.peers.get(&id).ok_or_else(disconnected)?;
            if peer.receipts.iter().any(|r| r == offer.id()) {
                drop(state);
                return link.send(&json!({"type":"fileComplete","id":offer.id()}));
            }
            if peer.block_files {
                drop(state);
                return link.send(&json!({"type":"fileRejected","id":offer.id()}));
            }
        }
        self.receive_file(&mut link, &id, &offer)
    }
}

struct Lease {
    node: Arc<Devices>,
    number: u64,
}
impl Drop for Lease {
    fn drop(&mut self) {
        let mut state = self.node.state();
        state.sockets.retain(|v| v.0 != self.number);
        state.outgoing.retain(|p| p.number != self.number);
    }
}
impl Drop for Devices {
    fn drop(&mut self) {
        self.stop()
    }
}

#[cfg(test)]
mod tests;
