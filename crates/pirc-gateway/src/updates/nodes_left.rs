//! Nodes an update leaves behind (P38, P66). The updater on the Gateway
//! host updates the Gateway and the chat node; the updater on a node host
//! (a participant) updates that node with them. A release that changes the
//! node protocol or a node's database schema would leave every other
//! registered node unable to connect unless its participant takes part, so
//! the Gateway refuses to prepare or approve such an update while a
//! registered node has no participant present, and names them: a node without
//! an updater, and a node that is offline. A release that changes neither
//! updates the Gateway host and the present participants; the other nodes
//! keep working and an offline participant's node is caught up when it
//! returns.

use std::collections::{HashMap, HashSet};

use pirc_release_info::parse_release_file;

use crate::app::App;
use crate::db::Store;
use crate::error::{ApiError, ApiResult};

/// What the target release changes for nodes: its node protocol and the
/// node schema it migrates to. `None`: the Gateway does not know the
/// release, and every node it would leave counts as left behind.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Target {
    pub node_protocol: u32,
    pub node_schema: i64,
}

/// The registered nodes, other than `covered` (the chat node, which the
/// updater updates with the Gateway) and the nodes in `present` (whose
/// participant takes part), that `target` would leave on an old node
/// protocol or schema. `schemas` holds the schema each connected node
/// reported; an offline node is taken to run the schema the connected nodes
/// run, and unknown when none reports one.
pub fn left_behind(
    registered: &[&str],
    covered: Option<&str>,
    present: &HashSet<String>,
    schemas: &HashMap<String, i64>,
    target: Option<Target>,
    node_protocol: u32,
) -> Vec<String> {
    let known = schemas.values().next().copied();
    let mut left: Vec<String> = registered
        .iter()
        .filter(|id| Some(**id) != covered && !present.contains(**id))
        .filter(|id| match target {
            None => true,
            Some(target) => {
                target.node_protocol != node_protocol
                    || schemas.get(**id).copied().or(known) != Some(target.node_schema)
            }
        })
        .map(|id| (*id).to_owned())
        .collect();
    left.sort();
    left
}

/// What the kept release facts say about `version`.
fn target(app: &App, version: &str) -> ApiResult<Option<Target>> {
    let checked = super::store::checked(&app.db.lock())?;
    Ok(checked.releases.iter().find_map(|release| {
        let file = parse_release_file(&release.file.to_string()).ok()?;
        (file.version.to_string() == version).then(|| Target {
            node_protocol: file.node_protocol,
            node_schema: i64::from(file.node_schema.target),
        })
    }))
}

/// Refuses an update to `version` that would leave a registered node
/// behind (`422 update_refused`, naming them).
pub fn check(app: &App, version: &str) -> ApiResult<()> {
    let covered = app.db.lock().assistant_node()?;
    let registered: Vec<&str> = app.config.node_tokens.keys().map(String::as_str).collect();
    // Nothing else is registered: nothing to look up.
    if registered.iter().all(|id| Some(*id) == covered.as_deref()) {
        return Ok(());
    }
    let schemas: HashMap<String, i64> = app
        .nodes
        .list()
        .into_iter()
        .filter_map(|node| Some((node.id, node.host?.schema)))
        .collect();
    let present = app.nodes.participants_present(crate::util::now_ms());
    let left = left_behind(
        &registered,
        covered.as_deref(),
        &present,
        &schemas,
        target(app, version)?,
        pirc_protocol::NODE_PROTOCOL_VERSION,
    );
    if left.is_empty() {
        return Ok(());
    }
    Err(ApiError::new(
        422,
        "update_refused",
        format!(
            "This update changes how nodes connect or store their data, and these nodes have \
             no updater running on their host that is connected now to update them with the \
             Gateway: {}. Start their updaters (docs/deploy/upgrades.md), update them by hand \
             together with the Gateway, or remove them from PIRC_NODE_TOKENS.",
            left.join(", ")
        ),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    const PROTOCOL: u32 = 22;

    fn schemas(pairs: &[(&str, i64)]) -> HashMap<String, i64> {
        pairs
            .iter()
            .map(|(id, schema)| ((*id).to_owned(), *schema))
            .collect()
    }

    #[test]
    fn only_a_release_that_changes_nodes_leaves_them_behind() {
        let registered = ["chat", "gpu", "laptop"];
        let none = HashSet::new();
        let same = Target {
            node_protocol: PROTOCOL,
            node_schema: 2104,
        };
        let connected = schemas(&[("chat", 2104), ("gpu", 2104)]);
        // Neither changes: the other nodes keep working.
        assert!(
            left_behind(
                &registered,
                Some("chat"),
                &none,
                &connected,
                Some(same),
                PROTOCOL
            )
            .is_empty()
        );
        // A new node protocol: every node but the chat node.
        let protocol = Target {
            node_protocol: PROTOCOL + 1,
            ..same
        };
        assert_eq!(
            left_behind(
                &registered,
                Some("chat"),
                &none,
                &connected,
                Some(protocol),
                PROTOCOL
            ),
            ["gpu", "laptop"]
        );
        // A new node schema.
        let schema = Target {
            node_schema: 2105,
            ..same
        };
        assert_eq!(
            left_behind(
                &registered,
                Some("chat"),
                &none,
                &connected,
                Some(schema),
                PROTOCOL
            ),
            ["gpu", "laptop"]
        );
        // A release the Gateway does not know, or no schema known at all.
        assert_eq!(
            left_behind(&registered, Some("chat"), &none, &connected, None, PROTOCOL),
            ["gpu", "laptop"]
        );
        assert_eq!(
            left_behind(
                &registered,
                Some("chat"),
                &none,
                &HashMap::new(),
                Some(same),
                PROTOCOL
            ),
            ["gpu", "laptop"]
        );
        // Without a chat node, every registered node counts.
        assert_eq!(
            left_behind(
                &registered,
                None,
                &none,
                &connected,
                Some(protocol),
                PROTOCOL
            ),
            ["chat", "gpu", "laptop"]
        );
        // A node whose participant is present takes part, whatever changes.
        let gpu: HashSet<String> = ["gpu".to_owned()].into();
        assert_eq!(
            left_behind(
                &registered,
                Some("chat"),
                &gpu,
                &connected,
                Some(protocol),
                PROTOCOL
            ),
            ["laptop"]
        );
        assert_eq!(
            left_behind(&registered, Some("chat"), &gpu, &connected, None, PROTOCOL),
            ["laptop"]
        );
    }
}
