use super::*;
use ring::digest::{SHA256, digest};
#[test]
fn partial_is_scoped_and_resume_verifies_the_prefix() {
    let root = tempfile::tempdir().unwrap();
    let start = |name: &str| {
        Devices::start(
            name.to_owned(),
            Ipv4Addr::LOCALHOST,
            &root.path().join(name),
            root.path().join(name).join("files"),
            [9; 32],
        )
        .unwrap()
    };
    let sender = start("Sender");
    let receiver = start("Receiver");
    let id = sender.pair(&receiver.invite().unwrap()).unwrap();
    let key = sender.state().book.peers[&id].key;
    let connect = || sender.connect(receiver.address, &id, &key).unwrap();
    let offer = json!({"type":"fileOffer","id":"once","name":"note","size":6,"binaryChunks":true});
    {
        let (_lease, mut session) = connect();
        session.send(&offer).unwrap();
        assert_eq!(session.receive().unwrap()["offset"], 0);
        session.send_chunk("once", 0, b"abc").unwrap();
    }
    for _ in 0..100 {
        if !receiver.state().partials.is_empty() {
            break;
        }
        thread::sleep(Duration::from_millis(10));
    }
    assert!(!receiver.inbox.join("note").exists());
    let (_lease, mut session) = connect();
    session.send(&offer).unwrap();
    assert_eq!(session.receive().unwrap()["offset"], 3);
    session.send_chunk("once", 3, b"def").unwrap();
    let sha: String = digest(&SHA256, b"abcdef")
        .as_ref()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    session
        .send(&json!({"type":"fileEnd","id":"once","sha256":sha}))
        .unwrap();
    assert_eq!(session.receive().unwrap()["type"], "fileComplete");
    assert_eq!(fs::read(receiver.inbox.join("note")).unwrap(), b"abcdef");
    let (_lease, mut session) = connect();
    session.send(&offer).unwrap();
    assert_eq!(session.receive().unwrap()["type"], "fileComplete");
    assert_eq!(fs::read_dir(&receiver.inbox).unwrap().count(), 1);
}

#[test]
fn process_loss_between_rename_and_receipt_preserves_exactly_one_file() {
    let root = tempfile::tempdir().unwrap();
    let start = |name: &str| {
        Devices::start(
            name.into(),
            Ipv4Addr::LOCALHOST,
            &root.path().join(name),
            root.path().join(name).join("files"),
            [9; 32],
        )
        .unwrap()
    };
    let a = start("A");
    let b = start("B");
    let id = a.pair(&b.invite().unwrap()).unwrap();
    let source = root.path().join("file");
    fs::write(&source, "original").unwrap();
    let transfer = a.enqueue(&id, &source).unwrap();
    let mut book = b.vault.load().unwrap();
    let mut digest = ring::digest::Context::new(&SHA256);
    digest.update(b"original");
    book.publishing = Some(crate::inbox::Publishing {
        peer: id.clone(),
        transfer: transfer.clone(),
        name: "file".into(),
        digest: crate::transfer::hex(digest),
    });
    b.vault.save(&book).unwrap();
    fs::write(b.inbox.join("file"), "original").unwrap();
    b.stop();
    let b = start("B");
    a.retry(&transfer).unwrap();
    assert_eq!(fs::read_dir(&b.inbox).unwrap().count(), 1);
    assert_eq!(fs::read(b.inbox.join("file")).unwrap(), b"original");
}
