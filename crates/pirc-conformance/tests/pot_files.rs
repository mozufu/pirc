//! A user sends a pot a PDF and a picture, and the pot sends a file back (P91). The
//! Gateway, the chat node and the agent are the real executables; only the model is
//! scripted.

mod pot_delivery_support;

use base64::Engine as _;
use pirc_conformance::{Reply, browser_headers};
use pot_delivery_support::{World, world};
use serde_json::{Value, json};
use sha2::{Digest as _, Sha256};

/// A page whose text is not compressed, so that `grep` reads it: the program for real
/// ones is checked in the image (`deploy/docker/smoke.sh`).
const PDF: &[u8] = b"%PDF-1.4
1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj
2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj
3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]/Contents 4 0 R>>endobj
4 0 obj<</Length 44>>stream
BT /F 18 Tf 20 100 Td (Order number 7731) Tj ET
endstream endobj
trailer<</Root 1 0 R>>
%%EOF";

/// A 1 x 1 picture.
const PNG: &str = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==";

/// Brings a file to the Gateway, in one piece.
async fn upload(world: &World, id: &str, name: &str, mime: &str, bytes: &[u8]) {
    let base = format!("/api/threads/{}/files", world.thread);
    let sha256: String = Sha256::digest(bytes)
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect();
    world
        .post(
            &base,
            json!({ "fileId": id, "name": name, "mimeType": mime,
                    "byteSize": bytes.len(), "sha256": sha256 }),
        )
        .await;
    let taken = world
        .api
        .send_bytes(
            "PUT",
            &format!("{base}/{id}?offset=0"),
            &browser_headers(),
            Some("application/octet-stream"),
            bytes.to_vec(),
        )
        .await;
    assert_eq!(taken.body["file"]["ready"], true, "{}", taken.body);
}

fn bash(id: &str, command: &str) -> Reply {
    Reply::Tool {
        id: id.into(),
        name: "bash".into(),
        args: json!({ "command": command }),
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_pot_reads_a_pdf_and_a_picture_and_sends_a_file_back() {
    let Some(mut world) = world().await else {
        return;
    };
    // The fake model takes pictures.
    let file = world.cluster.models_file().to_owned();
    let mut models: Value = serde_json::from_slice(&std::fs::read(&file).unwrap()).unwrap();
    models["providers"]["fake"]["models"][0]["input"] = json!(["text", "image"]);
    std::fs::write(&file, serde_json::to_vec_pretty(&models).unwrap()).unwrap();
    world.cluster.restart_gateway(false).await;

    let picture = base64::engine::general_purpose::STANDARD
        .decode(PNG)
        .unwrap();
    upload(&world, "file-order", "order.pdf", "application/pdf", PDF).await;
    upload(&world, "file-photo", "photo.png", "image/png", &picture).await;
    world.cluster.llm.push([
        bash(
            "c1",
            "find . -name '*order.pdf' -exec grep -a -o 'Order number [0-9]*' {} +",
        ),
        Reply::Tool {
            id: "c2".into(),
            name: "ptc".into(),
            args: json!({ "code": "const found = await tools.bash({ command: \"find . -name '*order.pdf'\" });\n\
                                   return await tools.send_file({ path: found.output.trim() });" }),
        },
        Reply::Text("ALL-DONE".into()),
    ]);
    world
        .post(
            &format!("/api/threads/{}/messages", world.thread),
            json!({ "body": "Which order is this?", "fileIds": ["file-order", "file-photo"] }),
        )
        .await;
    world.sees("ALL-DONE").await;

    let asked = world.cluster.llm.requests();
    // The picture came as a picture, and the PDF as a file with its path.
    let first = asked[0].to_string();
    assert!(first.contains(PNG), "{first}");
    assert!(first.contains("order.pdf"), "{first}");
    assert!(!first.contains("7731"), "{first}");
    // What the pot read in it reached the model.
    let second = asked[1].to_string();
    assert!(second.contains("Order number 7731"), "{second}");

    let page = world
        .get(&format!("/api/threads/{}/messages", world.thread))
        .await;
    let messages = page["messages"].as_array().unwrap();
    let asked_with: Vec<&Value> = messages[0]["files"]
        .as_array()
        .unwrap()
        .iter()
        .map(|file| &file["name"])
        .collect();
    assert_eq!(asked_with, ["order.pdf", "photo.png"]);
    let sent = messages
        .iter()
        .filter(|message| message["authorKind"] == "pot")
        .find_map(|message| message["files"].get(0))
        .unwrap_or_else(|| panic!("no file from the pot: {page}"));
    assert!(sent["name"].as_str().unwrap().ends_with("order.pdf"));
    assert_eq!(sent["mimeType"], "application/pdf");
    assert_eq!(sent["byteSize"], PDF.len());
}
