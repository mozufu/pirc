//! The ledger keeps each request for 400 days. After that the requests of one
//! day that say the same about who, what and how it was paid for become one
//! row holding their totals (plans/usage.md, Retention).

use rusqlite::{Connection, TransactionBehavior, params};

use crate::pots::budget;

/// How long each request is kept.
const DETAIL_DAYS: i64 = 400;
const DAY_MS: i64 = 24 * 60 * 60 * 1000;

/// Add up the days of `zone` that ended more than [`DETAIL_DAYS`] ago and
/// remove their requests. A day's row is stamped with its noon, so that it
/// stays on the same date for a reader in a nearby zone.
pub fn sweep(conn: &Connection, zone: &str, now: i64) -> rusqlite::Result<usize> {
    let cutoff = budget::windows(zone, now - DETAIL_DAYS * DAY_MS).day_start;
    let mut removed = 0;
    loop {
        // A row of totals has no node.
        let oldest: Option<i64> = conn.query_row(
            "SELECT min(at) FROM usage_events WHERE at<?1 AND node_id<>''",
            [cutoff],
            |row| row.get(0),
        )?;
        let Some(oldest) = oldest else {
            return Ok(removed);
        };
        let day = budget::windows(zone, oldest);
        let (start, end) = (day.day_start, day.day_end.min(cutoff));
        let tx = rusqlite::Transaction::new_unchecked(conn, TransactionBehavior::Immediate)?;
        tx.execute(
            "INSERT INTO usage_events(at,owner_user,node_id,node_session,actor_kind,actor_id,
               purpose,provider,model,auth_kind,plan,input_tokens,output_tokens,cache_read_tokens,
               cache_write_tokens,cost_micros,api_equiv_micros,outcome,estimated,requests)
             SELECT ?3,owner_user,'','',actor_kind,actor_id,purpose,provider,model,auth_kind,plan,
               SUM(input_tokens),SUM(output_tokens),SUM(cache_read_tokens),SUM(cache_write_tokens),
               SUM(cost_micros),SUM(api_equiv_micros),'ok',estimated,SUM(requests)
             FROM usage_events WHERE at>=?1 AND at<?2 AND node_id<>''
             GROUP BY owner_user,actor_kind,actor_id,purpose,provider,model,auth_kind,plan,
               estimated,cost_micros IS NULL,api_equiv_micros IS NULL",
            params![
                start,
                end,
                day.day_start + (day.day_end - day.day_start) / 2
            ],
        )?;
        removed += tx.execute(
            "DELETE FROM usage_events WHERE at>=?1 AND at<?2 AND node_id<>''",
            params![start, end],
        )?;
        tx.commit()?;
    }
}
