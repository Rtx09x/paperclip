//! Invoked by scripts/verify-core.sh with isolated Swift storage and credentials.
use paperclip_core::{pcl1::Session, transfer::Offer};
use serde_json::json;
use std::{
    env, fs,
    io::{self, Read},
    net::TcpStream,
    path::PathBuf,
    time::Duration,
};

#[test]
#[ignore = "requires the Swift link harness"]
fn swift_transfers() -> io::Result<()> {
    let mut secret = [0; 32];
    io::stdin().read_exact(&mut secret)?;
    let root = PathBuf::from(env::var_os("PAPERCLIP_CHECK").unwrap());
    let address = (
        [127, 0, 0, 1],
        env::var("PAPERCLIP_PORT").unwrap().parse::<u16>().unwrap(),
    );
    let connect = || -> io::Result<_> {
        let socket = TcpStream::connect_timeout(&address.into(), Duration::from_secs(4))?;
        socket.set_read_timeout(Some(Duration::from_secs(8)))?;
        socket.set_write_timeout(Some(Duration::from_secs(8)))?;
        let observer = socket.try_clone()?;
        let mut link = Session::connect(socket, &secret, "Rust peer")?;
        assert_eq!(link.receive()?["state"], "awake");
        Ok((link, observer))
    };
    let (mut link, observer) = connect()?;
    let data: Vec<u8> = (0..965 * 1024).map(|i| (i * 17 + 9) as u8).collect();
    let offer = Offer::new("rust-é", "rust-é.bin", data.len() as u64)?;
    // Wait for the first receipt to hit the socket, then disconnect without
    // ever decoding it. Only the second session can establish the outcome.
    link.send(&json!({"type":"fileOffer","id":offer.id(),"name":offer.name(),"size":offer.size(),"binaryChunks":true}))?;
    assert_eq!(link.receive()?["type"], "fileAccept");
    let mut offset = 0;
    for chunk in data.chunks(paperclip_core::pcl1::CHUNK_SIZE) {
        link.send_chunk(offer.id(), offset, chunk)?;
        offset += chunk.len() as u64;
    }
    let hash = ring::digest::digest(&ring::digest::SHA256, &data);
    let sha256: String = hash.as_ref().iter().map(|b| format!("{b:02x}")).collect();
    link.send(&json!({"type":"fileEnd","id":offer.id(),"sha256":sha256}))?;
    assert_eq!(observer.peek(&mut [0])?, 1);
    drop((link, observer));
    let (mut link, _) = connect()?;
    offer.send(&mut link, io::empty())?;
    let received = root.join("Received");
    for entry in fs::read_dir(&received)? {
        let path = entry?.path();
        if path.ends_with(".paperclip-partials") {
            assert_eq!(fs::read_dir(path)?.count(), 0);
        } else {
            assert_eq!(fs::read(path)?, data);
        }
    }
    assert_eq!(
        fs::read_dir(&received)?
            .filter(|entry| entry.as_ref().unwrap().path().is_file())
            .count(),
        1
    );
    assert_eq!(fs::read(received.join(offer.name()))?, data);
    link.send(&json!({"type":"testFileSend"}))?;
    let incoming = Offer::parse(&link.receive()?)?;
    assert_eq!(incoming.size(), 965 * 1024);
    let target = root.join("rust-received.bin");
    incoming.receive(&mut link, fs::File::create_new(&target)?, |f| f.sync_all())?;
    assert_eq!(fs::read(target)?, fs::read(root.join("swift-fixture.bin"))?);
    link.send(&json!({"type":"ping","id":"after-file"}))?;
    assert_eq!(link.receive()?["type"], "pong");
    Ok(())
}
