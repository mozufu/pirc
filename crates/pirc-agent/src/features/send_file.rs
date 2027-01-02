//! `send_file` (P91): a file from the agent's folder for the user. The node
//! opens and copies it (operation `file.send`, pirc-node's
//! `runner/files.rs`); a pot's file goes on to the Gateway with a message
//! (`pot.file.send`).

use std::rc::Rc;
use std::time::Duration;

use serde_json::{Map, Value, json};

use super::pot::not_run_yet;
use crate::agent::Agent;
use crate::channels::process_gateway;
use crate::feature::Feature;
use crate::tools::result_schema::{fields, num, str_};
use crate::tools::{Tool, ToolContext, ToolResult, ToolSpec, spec_tool, typed};

pub const SEND_FILE_TOOL: &str = "send_file";

/// A large file goes from the host to the Gateway before the answer.
const WAITS: Duration = Duration::from_secs(20 * 60);

pub fn feature() -> Rc<dyn Feature> {
    Rc::new(SendFileFeature)
}

struct SendFileFeature;

impl Feature for SendFileFeature {
    fn name(&self) -> &'static str {
        "send-file"
    }

    fn tools(&self, agent: &Rc<Agent>) -> Vec<Rc<dyn Tool>> {
        if process_gateway().is_none() {
            return Vec::new();
        }
        vec![Rc::new(SendFileTool::new(agent.config().mode().pot))]
    }
}

struct SendFileTool {
    spec: ToolSpec,
}

impl SendFileTool {
    fn new(pot: bool) -> Self {
        let string = |description: &str| json!({ "type": "string", "description": description });
        let mut properties = json!({
            "path": string("The file, relative to your folder or absolute inside it"),
        });
        if pot {
            properties["text"] = string("A message to go with it; without one the file goes alone");
            properties["threadId"] = string(
                "A thread you belong to; without it, and without toPot, the conversation you were woken from",
            );
            properties["toPot"] = string("Another pot's ID, to hand it to that pot");
        }
        Self {
            spec: ToolSpec::new(
                SEND_FILE_TOOL,
                json!({
                    "type": "object",
                    "properties": properties,
                    "required": ["path"],
                    "additionalProperties": false,
                }),
                Some(fields(
                    vec![
                        ("name", str_(Some("The name it is shown with"))),
                        ("bytes", num(Some("Its size"))),
                    ],
                    &[],
                )),
            ),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let gateway = process_gateway().ok_or("this agent has no host to hand the file to")?;
        let sent = gateway
            .gateway
            .request_for("file.send", args, Some(&ctx.signal), WAITS)
            .await;
        let answer = match sent {
            Ok(answer) => answer,
            Err(error) => return Ok(ToolResult::error(error.message().to_owned())),
        };
        if let Some(waiting) = pirc_protocol::pot_result::awaiting(&answer) {
            return Ok(ToolResult::awaiting_approval(not_run_yet(
                SEND_FILE_TOOL,
                &waiting,
            )));
        }
        let file = &answer["file"];
        let name = file["name"].as_str().unwrap_or_default();
        let to = if answer["woken"]
            .as_array()
            .is_some_and(|woken| !woken.is_empty())
        {
            format!("Sent {name}; it woke the pot.")
        } else {
            format!("Sent {name}.")
        };
        Ok(typed(
            to,
            json!({ "name": name, "bytes": file["byteSize"] }),
            Some(json!({ "file": file })),
            false,
        ))
    }
}

spec_tool!(SendFileTool, ptc: false);

/// For the mode tool registry test.
#[cfg(test)]
pub(crate) fn registered_tool_names() -> Vec<String> {
    vec![SEND_FILE_TOOL.to_owned()]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_pot_chooses_where_its_file_goes() {
        let has = |pot: bool, key: &str| {
            SendFileTool::new(pot).spec.parameters["properties"]
                .get(key)
                .is_some()
        };
        assert!(has(false, "path") && has(true, "path"));
        for key in ["text", "threadId", "toPot"] {
            assert!(has(true, key) && !has(false, key), "{key}");
        }
    }
}
