use paperclip_core::devices::Devices;
use std::{fs, net::Ipv4Addr, sync::Arc};
use tempfile::TempDir;
fn device(root: &TempDir, name: &str) -> Arc<Devices> {
    Devices::start(
        name.into(),
        Ipv4Addr::LOCALHOST,
        root.path(),
        root.path().join("inbox"),
        [4; 32],
    )
    .unwrap()
}
#[test]
fn three_devices_do_not_share_authority() {
    let (ra, rb, rc) = (
        TempDir::new().unwrap(),
        TempDir::new().unwrap(),
        TempDir::new().unwrap(),
    );
    let a = device(&ra, "Laptop");
    let b = device(&rb, "Phone");
    let c = device(&rc, "Phone");
    let code = a.invite().unwrap();
    let id = b.pair(&code).unwrap();
    assert!(c.pair(&code).is_err());
    let other = c.pair(&a.invite().unwrap()).unwrap();
    assert_ne!(id, other);
    let input = ra.path().join("résumé.pdf");
    fs::write(&input, b"first").unwrap();
    a.send(&id, &input).unwrap();
    assert_eq!(
        fs::read(rb.path().join("inbox/résumé.pdf")).unwrap(),
        b"first"
    );
    assert_eq!(fs::read_dir(rc.path().join("inbox")).unwrap().count(), 0);
    assert!(b.send(&other, &input).is_err());
    fs::write(&input, b"second").unwrap();
    a.send(&id, &input).unwrap();
    assert_eq!(
        fs::read(rb.path().join("inbox/résumé.pdf")).unwrap(),
        b"first"
    );
    assert_eq!(
        fs::read(rb.path().join("inbox/1 - résumé.pdf")).unwrap(),
        b"second"
    );
    a.forget(&id).unwrap();
    assert!(b.send(&id, &input).is_err());
    assert!(a.send(&id, &input).is_err());
    c.send(&other, &input).unwrap();
    assert_eq!(
        fs::read(ra.path().join("inbox/résumé.pdf")).unwrap(),
        b"second"
    );
}

#[test]
fn credentials_survive_restart_but_invitations_do_not() {
    let (ra, rb) = (TempDir::new().unwrap(), TempDir::new().unwrap());
    let a = device(&ra, "A");
    let b = device(&rb, "B");
    let id = b.pair(&a.invite().unwrap()).unwrap();
    let old = a.invite().unwrap();
    a.stop();
    assert!(
        Devices::start(
            "A".into(),
            Ipv4Addr::LOCALHOST,
            ra.path(),
            ra.path().join("inbox"),
            [9; 32]
        )
        .is_err()
    );
    let a = device(&ra, "A");
    assert!(b.pair(&old).is_err());
    let file = rb.path().join("note");
    fs::write(&file, b"ok").unwrap();
    b.send(&id, &file).unwrap();
    assert_eq!(a.snapshot()["peers"][0]["id"], id);
}

#[test]
fn text_is_private_single_use_and_bound_to_the_displayed_item() {
    let (ra, rb, rc) = (
        TempDir::new().unwrap(),
        TempDir::new().unwrap(),
        TempDir::new().unwrap(),
    );
    let a = device(&ra, "A");
    let b = device(&rb, "B");
    let c = device(&rc, "C");
    let id = a.pair(&b.invite().unwrap()).unwrap();
    let other = c.pair(&b.invite().unwrap()).unwrap();
    let token = || {
        b.snapshot()["peers"]
            .as_array()
            .unwrap()
            .iter()
            .find(|p| p["id"] == id)
            .unwrap()["textToken"]
            .as_str()
            .unwrap()
            .to_owned()
    };
    a.share_text(&id, "private text").unwrap();
    let first = token();
    assert!(!b.snapshot().to_string().contains("private text"));
    assert!(b.take_text(&other, &first).is_err());
    assert!(c.take_text(&id, &first).is_err());
    a.share_text(&id, "updated ✓").unwrap();
    assert!(b.take_text(&id, &first).is_err());
    let current = token();
    assert_eq!(b.take_text(&id, &current).unwrap(), "updated ✓");
    assert!(b.take_text(&id, &current).is_err());
    assert!(a.share_text(&id, &"x".repeat(65537)).is_err());
    a.share_text(&id, "another").unwrap();
    let last = token();
    b.forget(&id).unwrap();
    assert!(b.take_text(&id, &last).is_err());
}

#[test]
fn retry_after_relaunch_respects_original_file_and_recipient() {
    let (ra, rb) = (TempDir::new().unwrap(), TempDir::new().unwrap());
    let a = device(&ra, "A");
    let b = device(&rb, "B");
    let id = a.pair(&b.invite().unwrap()).unwrap();
    let file = ra.path().join("draft.txt");
    fs::write(&file, "draft").unwrap();
    let transfer = a.enqueue(&id, &file).unwrap();
    b.stop();
    assert!(a.retry(&transfer).is_err());
    a.stop();
    let a = device(&ra, "A");
    let _b = device(&rb, "B");
    assert_eq!(a.snapshot()["pending"][0]["id"], transfer);
    a.retry(&transfer).unwrap();
    assert_eq!(
        fs::read(rb.path().join("inbox/draft.txt")).unwrap(),
        b"draft"
    );
    assert!(a.retry(&transfer).is_err());
    let changed = a.enqueue(&id, &file).unwrap();
    fs::write(&file, "different").unwrap();
    assert!(a.retry(&changed).is_err());
    a.discard(&changed).unwrap();
    let revoked = a.enqueue(&id, &file).unwrap();
    a.forget(&id).unwrap();
    assert!(a.retry(&revoked).is_err());
    assert_eq!(a.snapshot()["pending"].as_array().unwrap().len(), 0);
    assert_eq!(fs::read_dir(rb.path().join("inbox")).unwrap().count(), 1);
}

#[test]
fn receiving_permission_is_directional_and_survives_restart() {
    let (ra, rb) = (TempDir::new().unwrap(), TempDir::new().unwrap());
    let a = device(&ra, "A");
    let b = device(&rb, "B");
    let id = a.pair(&b.invite().unwrap()).unwrap();
    let source = ra.path().join("note");
    fs::write(&source, "private").unwrap();
    let job = a.enqueue(&id, &source).unwrap();
    b.receive_files(&id, false).unwrap();
    b.stop();
    let b = device(&rb, "B");
    assert_eq!(
        a.retry(&job).unwrap_err().kind(),
        std::io::ErrorKind::PermissionDenied
    );
    assert_eq!(fs::read_dir(rb.path().join("inbox")).unwrap().count(), 0);
    b.send(&id, &source).unwrap();
    a.share_text(&id, "still available").unwrap();
    b.receive_files(&id, true).unwrap();
    a.retry(&job).unwrap();
    assert_eq!(fs::read(rb.path().join("inbox/note")).unwrap(), b"private");
}
