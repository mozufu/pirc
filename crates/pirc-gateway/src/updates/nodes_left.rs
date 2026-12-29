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

use pirc_release_info::{Version, parse_release_file};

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

/// The registered nodes an update would leave behind.
pub struct Missing {
    pub nodes: Vec<String>,
    /// Those of them on the Gateway's own host, which no participant can
    /// reach there.
    hosted: Vec<String>,
}

/// The registered nodes without what an update to `version` needs: a
/// participant that is present and whose node runs a release that can take
/// part (none newer than `from`, when the plan is known).
pub fn missing(app: &App, version: &str, from: Option<&str>) -> ApiResult<Missing> {
    let none = Missing {
        nodes: Vec::new(),
        hosted: Vec::new(),
    };
    let covered = app.db.lock().assistant_node()?;
    let registered: Vec<&str> = app.config.node_tokens.keys().map(String::as_str).collect();
    // Nothing else is registered: nothing to look up.
    if registered.iter().all(|id| Some(*id) == covered.as_deref()) {
        return Ok(none);
    }
    let connected = app.nodes.list();
    let schemas: HashMap<String, i64> = connected
        .iter()
        .filter_map(|node| Some((node.id.clone(), node.host.as_ref()?.schema)))
        .collect();
    // The chat node runs on the Gateway's host; a coding node on the same
    // machine is restarted by a native updater that has it registered.
    let machine_of = |id: &str| {
        connected
            .iter()
            .find(|node| node.id == id)
            .and_then(|node| node.host.as_ref()?.machine.as_deref())
    };
    let here = covered.as_deref().and_then(machine_of);
    let hosted: Vec<String> = registered
        .iter()
        .filter(|id| Some(**id) != covered.as_deref())
        .filter(|id| here.is_some() && machine_of(id) == here)
        .map(|id| (*id).to_owned())
        .collect();
    let held = app.nodes.held();
    let parse = |text: &str| Version::parse(text).ok();
    let cannot_take_part = |id: &str| {
        let installed = connected
            .iter()
            .find(|node| node.id == id)
            .and_then(|node| parse(&node.host.as_ref()?.version));
        matches!(
            (installed, from.and_then(parse), parse(version)),
            (Some(installed), Some(from), Some(to)) if installed > from && installed < to
        )
    };
    let mut present = app.nodes.participants_present(crate::util::now_ms());
    present.retain(|id| !held.contains(id) && !cannot_take_part(id));
    // With several nodes here it cannot be told which one is registered.
    if super::holding::seen(app).restarts_node && hosted.len() == 1 {
        present.extend(hosted.clone());
    }
    let nodes = left_behind(
        &registered,
        covered.as_deref(),
        &present,
        &schemas,
        target(app, version)?,
        pirc_protocol::NODE_PROTOCOL_VERSION,
    );
    Ok(Missing { nodes, hosted })
}

/// Refuses an update to `version` that would leave a registered node
/// behind (`422 update_refused`, naming them).
pub fn check(app: &App, version: &str) -> ApiResult<()> {
    let missing = missing(app, version, None)?;
    if missing.nodes.is_empty() {
        return Ok(());
    }
    let root = super::holding::seen(app).root;
    Err(ApiError::new(
        422,
        "update_refused",
        refusal(&missing, root.as_deref()),
    ))
}

fn refusal(missing: &Missing, root: Option<&str>) -> String {
    let mut text = format!(
        "This update changes how nodes connect or store their data, and these nodes have \
         no updater running on their host that is connected now to update them with the \
         Gateway: {}. Start their updaters (docs/deploy/upgrades.md), update them by hand \
         together with the Gateway, or remove them from PIRC_NODE_TOKENS.",
        missing.nodes.join(", ")
    );
    let here: Vec<&str> = missing
        .hosted
        .iter()
        .filter(|id| missing.nodes.contains(id))
        .map(String::as_str)
        .collect();
    if let Some(root) = root
        && !here.is_empty()
    {
        text.push_str(&format!(
            " {} runs on the Gateway's own computer: have the updater there restart it by \
             registering it, `{root}/current/bin/pirc-updater install --mode user --root {root} \
             --service node --name <the node's unit or label> --state <its PIRC_STATE_DIR>`.",
            here.join(", ")
        ));
    }
    text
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

    /// A node on the Gateway's own computer gets the command that works
    /// there.
    #[test]
    fn a_node_on_the_gateways_host_is_told_how_to_register() {
        let missing = Missing {
            nodes: vec!["desk".to_owned()],
            hosted: vec!["desk".to_owned()],
        };
        let text = refusal(&missing, Some("/opt/pirc"));
        assert!(
            text.contains(
                "/opt/pirc/current/bin/pirc-updater install --mode user --root /opt/pirc \
                 --service node"
            ),
            "{text}"
        );
        assert!(!refusal(&missing, None).contains("pirc-updater install"));
    }
}
