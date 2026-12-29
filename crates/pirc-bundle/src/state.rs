//! What a host's `snapshot` holds (P51): its database and its state files,
//! with node transcripts and uploads only when the release declares that it
//! rewrites them. The parts have fixed names in the bundle, whatever paths
//! the host is configured with, so a restore maps them back by name.

use std::path::{Path, PathBuf};

use crate::{BundleWriter, Kind, Manifest, Result, Role};

/// The Gateway's state, at the paths its configuration resolves to.
#[derive(Clone, Debug)]
pub struct GatewayState {
    /// `PIRC_STATE_DIR`.
    pub state_dir: PathBuf,
    /// `PIRC_DATABASE_PATH` (default `<state>/gateway.sqlite`).
    pub database_path: PathBuf,
}

impl GatewayState {
    /// The database's part name.
    pub const DATABASE: &'static str = "gateway.sqlite";
    /// The database, then the state files that exist: backend settings and
    /// subscription tokens, the push signing key and the local node's token.
    /// Every part holds secrets: the database holds device-token hashes and
    /// push subscription keys.
    pub const FILES: [&'static str; 4] = [
        "backends/settings.json",
        "vapid.json",
        "local-node-token",
        Self::PREFERENCES,
    ];
    /// The owner's agent preferences. A bundle written before it was copied
    /// lacks it, so a restore never removes it.
    pub const PREFERENCES: &'static str = "agent-preferences.json";

    /// Write the Gateway's pre-update snapshot to the new directory `root`.
    pub fn write_snapshot(&self, root: &Path, product_version: &str) -> Result<Manifest> {
        let writer = BundleWriter::create(root, Kind::Snapshot, Role::Gateway, product_version)?;
        removed_on_error(root, writer, |writer| {
            writer.add_database(Self::DATABASE, &self.database_path, "gateway", true)?;
            for name in Self::FILES {
                // Nothing on the way under the state directory is followed.
                writer.add_file_beneath(name, &self.state_dir, name, true)?;
            }
            Ok(())
        })
    }
}

/// A node's state (`pirc-node` or `pirc-node chat`), at the paths its
/// configuration resolves to.
#[derive(Clone, Debug)]
pub struct NodeState {
    /// [`Role::Chat`] or [`Role::Node`].
    pub role: Role,
    /// `PIRC_DATABASE_PATH`.
    pub database_path: PathBuf,
    /// `PIRC_WORKSPACE_MEMORY_DIR`.
    pub workspace_memory_dir: PathBuf,
    /// `PIRC_SESSIONS_DIR`: the transcripts.
    pub sessions_dir: PathBuf,
    /// `PIRC_UPLOADS_DIR`.
    pub uploads_dir: PathBuf,
}

impl NodeState {
    /// Write the node's pre-update snapshot to the new directory `root`: the
    /// database and the workspace memory ledgers, plus the transcripts and
    /// uploads when `with_transcripts_and_uploads` (the target release
    /// declares that it rewrites them, P51). Pots' working files (`chat/`),
    /// browser profiles and the sandbox cache are not part of it. A link at
    /// a tree's root or at the database is refused: the node owns them.
    pub fn write_snapshot(
        &self,
        root: &Path,
        product_version: &str,
        with_transcripts_and_uploads: bool,
    ) -> Result<Manifest> {
        if self.role == Role::Gateway {
            return Err(crate::Error::Invalid(
                "a node's state has the role chat or node".into(),
            ));
        }
        let writer = BundleWriter::create(root, Kind::Snapshot, self.role, product_version)?;
        removed_on_error(root, writer, |writer| {
            writer.add_database("node.sqlite", &self.database_path, "node", false)?;
            writer.add_tree_following(
                "workspace-memory",
                &self.workspace_memory_dir,
                false,
                false,
            )?;
            if with_transcripts_and_uploads {
                writer.add_tree_following("sessions", &self.sessions_dir, false, false)?;
                writer.add_tree_following("uploads", &self.uploads_dir, false, false)?;
            }
            Ok(())
        })
    }
}

/// Add the parts and finish; remove the half-written directory on failure.
fn removed_on_error(
    root: &Path,
    mut writer: BundleWriter,
    add: impl FnOnce(&mut BundleWriter) -> Result<()>,
) -> Result<Manifest> {
    let result = add(&mut writer).and_then(|()| writer.finish());
    if result.is_err() {
        let _ = std::fs::remove_dir_all(root);
    }
    result
}
