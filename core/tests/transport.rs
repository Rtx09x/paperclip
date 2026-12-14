use paperclip_core::{
    pcl1::{CHUNK_SIZE, Session, chunk_data},
    transfer::Offer,
};
use serde_json::json;
use std::{
    io::{self, Write},
    net::{TcpListener, TcpStream},
    thread,
    time::Duration,
};

fn sockets() -> (TcpStream, TcpStream) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let client = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
    let server = listener.accept().unwrap().0;
    for s in [&client, &server] {
        s.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
        s.set_write_timeout(Some(Duration::from_secs(3))).unwrap();
    }
    (client, server)
}

fn pair() -> (Session<TcpStream>, Session<TcpStream>) {
    let (a, b) = sockets();
    let host = thread::spawn(move || Session::accept(a, &[42; 32], "Host").unwrap());
    let peer = Session::connect(b, &[42; 32], "Client").unwrap();
    assert_eq!(peer.peer_name(), "Host");
    (peer, host.join().unwrap())
}

#[test]
fn rejects_another_relationships_credential() {
    let (a, b) = sockets();
    let host = thread::spawn(move || Session::accept(a, &[9; 32], "Host").is_err());
    assert!(Session::connect(b, &[8; 32], "Client").is_err());
    assert!(host.join().unwrap());
}

#[test]
fn interrupted_record_invalidates_both_directions() {
    for size in [0u32, 16, 524289, 32] {
        let (a, b) = sockets();
        let mut stream = b.try_clone().unwrap();
        let host = thread::spawn(move || Session::accept(a, &[42; 32], "Host").unwrap());
        drop(Session::connect(b, &[42; 32], "Client").unwrap());
        let mut receiver = host.join().unwrap();
        stream.write_all(&size.to_be_bytes()).unwrap();
        stream.write_all(&[0; 32]).unwrap();
        drop(stream);
        assert_eq!(
            receiver.read_record().unwrap_err().kind(),
            io::ErrorKind::InvalidData
        );
        assert!(receiver.send(&json!({"type":"ping"})).is_err());
    }
}

#[test]
fn verifies_file_before_commit_and_receipt() {
    for size in [0, CHUNK_SIZE * 2 + 3] {
        let (mut client, mut server) = pair();
        let send = thread::spawn(move || {
            let offer = Offer::new("content", "photo.jpg", size as u64).unwrap();
            offer.send(&mut client, &vec![7; size][..]).unwrap();
        });
        let offer = Offer::parse(&server.receive().unwrap()).unwrap();
        offer
            .receive(&mut server, Vec::new(), |bytes| {
                assert_eq!(bytes, vec![7; size]);
                Ok(())
            })
            .unwrap();
        send.join().unwrap();
    }
}

#[test]
fn corrupt_or_displaced_content_never_reaches_commit() {
    for offset in [0, 1] {
        let (mut client, mut server) = pair();
        client.send_chunk("id", offset, b"x").unwrap();
        client
            .send(&json!({"type":"fileEnd","id":"id","sha256":"wrong"}))
            .unwrap();
        let result = Offer::new("id", "note", 1)
            .unwrap()
            .receive(&mut server, Vec::new(), |_| panic!("unverified write"));
        assert_eq!(result.unwrap_err().kind(), io::ErrorKind::InvalidData);
    }
    for record in [vec![], vec![0; 10], vec![0; CHUNK_SIZE + 20]] {
        assert!(chunk_data(&record, "id", 0).is_err());
    }
}
