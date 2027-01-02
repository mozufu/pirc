//! The creation ID of a form (`creationId` of `POST /api/pots` and
//! `POST /api/threads`). The ID of what the form makes is derived from it, so
//! that the same form sent again finds what it already made.

use rusqlite::{Connection, params};
use serde_json::Value;
use sha2::{Digest, Sha256};

use crate::error::{ApiError, ApiResult};
use crate::util::{new_id, uuid_from};

#[derive(Clone, Copy)]
pub enum Kind {
    Pot,
    Group,
}

/// The ID to make something under, or what the form made before.
pub enum Id {
    Made(String),
    New(String),
}

/// Takes `creationId` out of a create request.
pub fn take(body: &mut Value) -> ApiResult<Option<String>> {
    match body.as_object_mut().and_then(|b| b.remove("creationId")) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(id))
            if (1..=64).contains(&id.len())
                && id
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_')) =>
        {
            Ok(Some(id))
        }
        Some(_) => Err(ApiError::invalid_input()),
    }
}

impl Kind {
    fn prefix(self) -> &'static str {
        match self {
            Self::Pot => "pot",
            Self::Group => "thread",
        }
    }

    fn derived(self, owner: &str, creation: &str) -> String {
        let mut hash = Sha256::new();
        for part in ["pirc.form-creation", owner, self.prefix(), creation] {
            hash.update((part.len() as u64).to_be_bytes());
            hash.update(part.as_bytes());
        }
        let mut bytes = [0; 16];
        bytes.copy_from_slice(&hash.finalize()[..16]);
        format!("{}_{}", self.prefix(), uuid_from(bytes))
    }
}

/// In the transaction that makes it: `creation` sent by `owner`. What was
/// deleted and is still named by something, the trash too, does not come back
/// to life: the form then gets a random ID.
pub fn id(conn: &Connection, owner: &str, kind: Kind, creation: &str) -> ApiResult<Id> {
    let id = kind.derived(owner, creation);
    let exists = match kind {
        Kind::Pot => "SELECT EXISTS(SELECT 1 FROM pots WHERE id=?1 AND owner_user=?2)",
        Kind::Group => "SELECT EXISTS(SELECT 1 FROM threads WHERE id=?1 AND owner_user=?2)",
    };
    let trashed = match kind {
        Kind::Pot => crate::trash::Kind::Pot,
        Kind::Group => crate::trash::Kind::Group,
    };
    if crate::trash::contains(conn, trashed, &id)? {
        return Ok(Id::New(new_id(kind.prefix())));
    }
    if conn.query_row(exists, params![id, owner], |r| r.get(0))? {
        return Ok(Id::Made(id));
    }
    let named = match kind {
        Kind::Pot => {
            "SELECT EXISTS(SELECT 1 FROM deleted_pot_appearances WHERE pot_id=?1)
               OR EXISTS(SELECT 1 FROM usage_events WHERE actor_kind='pot' AND actor_id=?1)
               OR EXISTS(SELECT 1 FROM budget_reservations WHERE pot_id=?1)"
        }
        Kind::Group => "SELECT EXISTS(SELECT 1 FROM pot_wakes WHERE thread_id=?1)",
    };
    if conn.query_row(named, [&id], |r| r.get(0))? {
        return Ok(Id::New(new_id(kind.prefix())));
    }
    Ok(Id::New(id))
}
