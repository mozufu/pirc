use super::*;
use crate::session_creation::uploads::tests::node;

#[tokio::test]
async fn a_file_is_copied_as_it_is_now() {
    let (dir, node, session) = node().await;
    let work = dir.path().join("repository");
    fs::create_dir_all(work.join("out")).unwrap();
    fs::write(work.join("out/報告.pdf"), b"first").unwrap();
    let (upload, name) = copy(&node, &session, "out/報告.pdf").unwrap();
    assert_eq!(
        (name.as_str(), &*upload.mime_type),
        ("報告.pdf", "application/pdf")
    );
    fs::write(work.join("out/報告.pdf"), b"second").unwrap();
    assert_eq!(
        crate::upload_origins::read_verified(&node.config.uploads_dir, &upload).unwrap(),
        b"first"
    );
    // By its absolute path too, and a picture by what is in it.
    let picture = work.join("chart");
    fs::write(
        &picture,
        b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR\0\0\0\x04\0\0\0\x03",
    )
    .unwrap();
    let (upload, _) = copy(&node, &session, &picture.display().to_string()).unwrap();
    assert_eq!(upload.mime_type, "image/png");
    assert_eq!(picture_size(&node, &upload), Some((4, 3)));

    forget(&node, &upload);
    assert!(!node.config.uploads_dir.join(&upload.storage_name).exists());
    assert!(node.db.lock().get_upload(&upload.id).is_err());
}

#[tokio::test]
async fn what_cannot_be_sent_is_said() {
    let (dir, node, session) = node().await;
    let work = dir.path().join("repository");
    fs::create_dir_all(work.join("folder")).unwrap();
    fs::write(dir.path().join("outside.txt"), "private").unwrap();
    std::os::unix::fs::symlink(dir.path().join("outside.txt"), work.join("link")).unwrap();
    // Sparse: only its size is large.
    File::create(work.join("large.bin"))
        .unwrap()
        .set_len(node.config.file_max_bytes + 1)
        .unwrap();
    for (path, status) in [
        ("none.pdf", 404),
        ("folder", 400),
        ("../outside.txt", 403),
        ("link", 403),
        ("large.bin", 413),
    ] {
        let refused = copy(&node, &session, path).unwrap_err();
        assert_eq!(refused.status, status, "{path}");
    }
    let left = fs::read_dir(&node.config.uploads_dir).map_or(0, |entries| {
        entries
            .flatten()
            .filter(|entry| entry.file_name().to_string_lossy().ends_with(".bin"))
            .count()
    });
    assert_eq!(left, 0);
}
