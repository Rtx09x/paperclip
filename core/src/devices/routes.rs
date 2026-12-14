//! Keep the known address fast. Only probe after a failed connection.
//! A probe contains no device name, stable ID, clipboard or file metadata.
//! The response is only a hint. The TCP session still authenticates the peer.
use super::{Devices, Lease, disconnected, local_address, random};
use crate::{pcl1::Session, trust::Peer};
use ring::hmac;
use std::{
    io,
    net::{Ipv4Addr, SocketAddr, SocketAddrV4, TcpStream, UdpSocket},
    sync::Arc,
    thread,
    time::{Duration, Instant},
};

fn key(secret: &[u8; 32]) -> hmac::Key {
    hmac::Key::new(hmac::HMAC_SHA256, secret)
}

fn challenge(nonce: &[u8], role: u8) -> Vec<u8> {
    [b"PaperClip/route/1".as_slice(), &[role], nonce].concat()
}

pub(super) fn local(ip: Ipv4Addr) -> bool {
    ip.is_private() || ip.is_link_local() || ip.is_loopback()
}

impl Devices {
    pub(super) fn current_address(&self) -> io::Result<SocketAddrV4> {
        if self.address.ip().is_loopback() {
            return Ok(self.address);
        }
        Ok(SocketAddrV4::new(local_address()?, self.address.port()))
    }

    pub(super) fn listen_for_probes(
        self: &Arc<Self>,
        bind: Ipv4Addr,
    ) -> io::Result<thread::JoinHandle<()>> {
        let socket = UdpSocket::bind((bind, self.address.port()))?;
        let weak = Arc::downgrade(self);
        thread::Builder::new()
            .name("PaperClip routes".into())
            .spawn(move || {
                let mut data = vec![0; 65_536];
                while let Ok((length, source)) = socket.recv_from(&mut data) {
                    let Some(node) = weak.upgrade() else { return };
                    let state = node.state();
                    if state.stopped {
                        return;
                    }
                    let SocketAddr::V4(addr) = source else {
                        continue;
                    };
                    if length != 48 || !local(*addr.ip()) {
                        continue;
                    }
                    let nonce = &data[..16];
                    let request = challenge(nonce, 0);
                    let reply = state
                        .book
                        .peers
                        .values()
                        .find(|peer| hmac::verify(&key(&peer.key), &request, &data[16..48]).is_ok())
                        .map(|peer| hmac::sign(&key(&peer.key), &challenge(nonce, 1)));
                    drop(state);
                    if let Some(mac) = reply {
                        let _ = socket.send_to(mac.as_ref(), source);
                    }
                }
            })
    }

    fn locate(&self, peer: &Peer, destination: Ipv4Addr) -> io::Result<SocketAddrV4> {
        let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))?;
        socket.set_broadcast(true)?;
        let nonce = random::<16>()?;
        let query = [
            nonce.as_slice(),
            hmac::sign(&key(&peer.key), &challenge(&nonce, 0)).as_ref(),
        ]
        .concat();
        socket.send_to(&query, (destination, peer.addr.port()))?;
        let expected = challenge(&nonce, 1);
        let mut reply = [0; 33];
        let end = Instant::now() + Duration::from_millis(900);
        while let Some(left) = end.checked_duration_since(Instant::now()) {
            socket.set_read_timeout(Some(left))?;
            let (len, source) = socket.recv_from(&mut reply)?;
            if let SocketAddr::V4(addr) = source
                && local(*addr.ip())
                && addr.port() == peer.addr.port()
                && hmac::verify(&key(&peer.key), &expected, &reply[..len]).is_ok()
            {
                return Ok(addr);
            }
        }
        Err(disconnected())
    }

    pub(super) fn remember_address(&self, id: &str, ip: Ipv4Addr) -> io::Result<()> {
        let mut state = self.state();
        if state.stopped || !local(ip) {
            return Err(disconnected());
        }
        let peer = state.book.peers.get(id).ok_or_else(disconnected)?;
        if *peer.addr.ip() != ip {
            let mut next = state.book.clone();
            next.peers.get_mut(id).unwrap().addr.set_ip(ip);
            self.vault.save(&next)?;
            state.book = next;
        }
        Ok(())
    }

    pub(super) fn open_peer(
        self: &Arc<Self>,
        id: &str,
        peer: &Peer,
    ) -> io::Result<(Lease, Session<TcpStream>)> {
        let session = match self.connect(peer.addr, id, &peer.key) {
            Ok(result) => result,
            Err(original) => {
                if self.state().stopped || peer.addr.ip().is_loopback() {
                    return Err(original);
                }
                let addr = self.locate(peer, Ipv4Addr::BROADCAST).map_err(|_| io::Error::other(
                    "Couldn’t find this device. Open PaperClip on both devices and check the local network."
                ))?;
                let session = self.connect(addr, id, &peer.key)?;
                self.remember_address(id, *addr.ip())?;
                session
            }
        };
        let state = self.state();
        if state.stopped || !state.book.peers.contains_key(id) {
            return Err(disconnected());
        }
        Ok(session)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn authenticated_probe_repairs_a_stale_address() {
        let dir = tempfile::tempdir().unwrap();
        let start = |name: &str| {
            Devices::start(
                name.into(),
                Ipv4Addr::LOCALHOST,
                &dir.path().join(name),
                dir.path().join(name).join("inbox"),
                [1; 32],
            )
            .unwrap()
        };
        let a = start("A");
        let b = start("B");
        let id = a.pair(&b.invite().unwrap()).unwrap();
        a.remember_address(&id, Ipv4Addr::new(192, 168, 0, 3))
            .unwrap();
        let peer = a.state().book.peers[&id].clone();
        let hint = a.locate(&peer, Ipv4Addr::LOCALHOST).unwrap();
        assert_eq!(hint, b.address);
        a.remember_address(&id, *hint.ip()).unwrap();
        assert_eq!(a.vault.load().unwrap().peers[&id].addr, b.address);
        b.forget(&id).unwrap();
        assert!(a.locate(&peer, Ipv4Addr::LOCALHOST).is_err());
    }
}
