//! The step to 1137 (P76, `pots/appearance.sql`): every pot gets a new default
//! creature, the old pot appearance columns go and the pictures they named are
//! released; nothing else is touched.

use super::*;

/// The schema as 1136 left it.
fn schema_1136() -> String {
    format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\nPRAGMA user_version = {M10_DRAIN_FENCE_SCHEMA_VERSION};"
    )
}

fn open_1136(rows: &str) -> (tempfile::TempDir, Db) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!("{}\n{rows}", schema_1136()))
        .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    (dir, db)
}

fn columns(conn: &Connection, table: &str) -> Vec<String> {
    conn.prepare(&format!("SELECT name FROM pragma_table_info('{table}')"))
        .unwrap()
        .query_map([], |r| r.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap()
}

#[test]
fn gives_pots_a_new_default_and_releases_their_pictures() {
    let (_dir, db) = open_1136(
        "INSERT INTO images (id,owner_user,mime_type,bytes,created_at) VALUES
          ('img-pot','alice','image/png',x'89504e470d0a1a0a',1),
          ('img-shared-group','alice','image/png',x'89504e470d0a1a0a',1),
          ('img-shared-me','alice','image/png',x'89504e470d0a1a0a',1),
          ('img-group','alice','image/png',x'89504e470d0a1a0a',1),
          ('img-lost','alice','image/png',x'89504e470d0a1a0a',1);
         INSERT INTO pots (id,owner_user,name,avatar_color,avatar_upload,created_at,updated_at) VALUES
          ('p-c','alice','C',4,NULL,3,3), ('p-a','alice','A',5,'img-pot',1,1),
          ('p-b','alice','B',2,'img-shared-group',2,2), ('p-d','alice','D',3,'img-shared-me',4,4),
          ('p-e','alice','E',1,'img-gone',5,5), ('b-1','bob','Bob',2,NULL,6,6);
         INSERT INTO pot_permissions (pot_id) VALUES ('p-a'),('p-b'),('p-c'),('p-d'),('p-e'),('b-1');
         INSERT INTO pot_runtime (pot_id) VALUES ('p-a'),('p-b'),('p-c'),('p-d'),('p-e'),('b-1');
         INSERT INTO threads (id,owner_user,kind,name,avatar_color,avatar_image,pot_a,created_at,updated_at)
          VALUES ('t-group','alice','group','Team',3,'img-shared-group',NULL,1,1),
                 ('t-direct','alice','direct','A',NULL,NULL,'p-a',1,1);
         INSERT INTO user_profiles (owner_user,display_name,avatar_color,avatar_image,updated_at)
          VALUES ('alice','Alice',2,'img-shared-me',1);
         INSERT INTO messages (id,thread_id,seq,author_kind,author_id,body,created_at)
          VALUES ('m1','t-direct',1,'pot','p-a','Hello',1);
         INSERT INTO pot_activity (id,owner_user,pot_id,pot_name,pot_avatar_color,at,kind,summary) VALUES
          ('act-live','alice','p-a','A',5,1,'created','A was created'),
          ('act-gone','alice',NULL,'Deleted',3,2,'deleted','The user deleted Deleted');",
    );
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let fresh = Db::memory();
    assert_eq!(schema_objects(&conn), schema_objects(&fresh.lock()));
    let broken: i64 = conn
        .query_row("SELECT count(*) FROM pragma_foreign_key_check", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(broken, 0);

    // Colour first, then shape, per owner, over the IDs in order.
    let looks: Vec<(String, String, i64, String, Option<i64>)> = conn
        .prepare(
            "SELECT id,avatar_kind,avatar_swatch,avatar_shape,avatar_seed FROM pots ORDER BY id",
        )
        .unwrap()
        .query_map([], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
        })
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    let creature = |id: &str, swatch: i64| {
        (
            id.to_owned(),
            "creature".to_owned(),
            swatch,
            "blob".to_owned(),
            None,
        )
    };
    assert_eq!(
        looks,
        [
            creature("b-1", 1),
            creature("p-a", 1),
            creature("p-b", 2),
            creature("p-c", 3),
            creature("p-d", 4),
            creature("p-e", 5),
        ]
    );

    // The old columns are gone from pots only; groups and the user keep theirs.
    let pots = columns(&conn, "pots");
    assert!(!pots.contains(&"avatar_color".to_owned()));
    assert!(!pots.contains(&"avatar_upload".to_owned()));
    assert!(columns(&conn, "threads").contains(&"avatar_color".to_owned()));
    assert!(columns(&conn, "user_profiles").contains(&"avatar_color".to_owned()));
    assert!(!columns(&conn, "pot_activity").contains(&"pot_avatar_color".to_owned()));

    // A picture the old pots named goes, unless a group or the user shares it.
    let images: Vec<(String, String)> = conn
        .prepare("SELECT id,role FROM images ORDER BY id")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    let avatar = |id: &str| (id.to_owned(), "avatar".to_owned());
    assert_eq!(
        images,
        [
            avatar("img-group"),
            avatar("img-lost"),
            avatar("img-shared-group"),
            avatar("img-shared-me")
        ]
    );

    // Nothing else is touched.
    let kept: (i64, i64, i64, i64, i64, String) = conn
        .query_row(
            "SELECT (SELECT count(*) FROM pot_permissions),(SELECT count(*) FROM pot_runtime),
              (SELECT count(*) FROM messages),(SELECT avatar_color FROM threads WHERE id='t-group'),
              (SELECT avatar_color FROM user_profiles),(SELECT name FROM pots WHERE id='p-c')",
            [],
            |r| {
                Ok((
                    r.get(0)?,
                    r.get(1)?,
                    r.get(2)?,
                    r.get(3)?,
                    r.get(4)?,
                    r.get(5)?,
                ))
            },
        )
        .unwrap();
    assert_eq!(kept, (6, 6, 1, 3, 2, "C".to_owned()));

    // Activity of a pot that exists snapshots its new look; the rest read as
    // the default creature.
    let snapshots: Vec<(String, String, i64, String)> = conn
        .prepare(
            "SELECT id,pot_avatar_kind,pot_avatar_swatch,pot_avatar_shape FROM pot_activity ORDER BY id",
        )
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    let snapshot = |id: &str| (id.to_owned(), "creature".to_owned(), 1, "blob".to_owned());
    assert_eq!(snapshots, [snapshot("act-gone"), snapshot("act-live")]);
}

/// With more pots than combinations the stagger wraps: colour 8 times, shape
/// 20 times, 160 combinations.
#[test]
fn walks_the_160_combinations_and_wraps() {
    let (_dir, db) = open_1136(
        "WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM n WHERE i<169)
         INSERT INTO pots (id,owner_user,name,created_at,updated_at)
          SELECT printf('p%03d',i),'alice','Pot',1,1 FROM n;",
    );
    let conn = db.lock();
    let look = |id: &str| -> (i64, String) {
        conn.query_row(
            "SELECT avatar_swatch,avatar_shape FROM pots WHERE id=?1",
            [id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap()
    };
    assert_eq!(look("p000"), (1, "blob".to_owned()));
    assert_eq!(look("p007"), (8, "blob".to_owned()));
    assert_eq!(look("p008"), (1, "circle".to_owned()));
    assert_eq!(look("p159"), (8, "cat".to_owned()));
    assert_eq!(look("p160"), (1, "blob".to_owned()));
    assert_eq!(look("p169"), (2, "circle".to_owned()));
}

/// The shape IDs in the CHECK constraints are the 20 `shapes` keys of the
/// design data, in its order.
#[test]
fn the_shapes_are_the_design_data_keys() {
    let data: serde_json::Value = serde_json::from_str(include_str!(
        "../../../../../docs/design/data/pot-avatar.json"
    ))
    .unwrap();
    let keys: Vec<&str> = data["shapes"]
        .as_object()
        .unwrap()
        .keys()
        .map(String::as_str)
        .collect();
    assert_eq!(keys, crate::pots::appearance::SHAPES);
    let swatches = data["palette"]["default"].as_array().unwrap().len() as i64;
    assert_eq!(swatches, crate::pots::appearance::CREATURE_SWATCHES);
    let sql = include_str!("../../pots/appearance.sql");
    for shape in keys {
        assert!(sql.contains(&format!("'{shape}'")), "{shape}");
    }
}

/// The CHECK constraints state every range and combination of a pot's
/// appearance (`pots/appearance.sql`).
#[test]
fn pots_check_every_range_and_combination_of_an_appearance() {
    let db = Db::memory();
    let conn = db.lock();
    conn.execute_batch(
        "INSERT INTO images (id,owner_user,mime_type,bytes,created_at,role) VALUES
          ('o','alice','image/png',x'89504e470d0a1a0a',1,'original'),
          ('t','alice','image/png',x'89504e470d0a1a0a',1,'thumbnail');
         INSERT INTO pots (id,owner_user,name,created_at,updated_at) VALUES ('p','alice','Pot',1,1);",
    )
    .unwrap();
    let look: (String, i64, String, Option<i64>) = conn
        .query_row(
            "SELECT avatar_kind,avatar_swatch,avatar_shape,avatar_seed FROM pots WHERE id='p'",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
        )
        .unwrap();
    assert_eq!(look, ("creature".to_owned(), 1, "blob".to_owned(), None));
    let set = |sets: &str| conn.execute(&format!("UPDATE pots SET {sets} WHERE id='p'"), []);
    let image = "avatar_kind='image',avatar_swatch=NULL,avatar_shape=NULL,avatar_seed=NULL,
        avatar_image_original='o',avatar_image_thumbnail='t',avatar_image_center_x=0.5,
        avatar_image_center_y=0.5,avatar_image_scale=1.5,avatar_image_brightness=10";
    let clear_image = "avatar_image_original=NULL,avatar_image_thumbnail=NULL,
        avatar_image_center_x=NULL,avatar_image_center_y=NULL,avatar_image_scale=NULL,
        avatar_image_brightness=NULL";
    // What is allowed.
    for ok in [
        "avatar_swatch=8,avatar_shape='cat'".to_owned(),
        "avatar_swatch=3,avatar_shape='random',avatar_seed=4294967295".to_owned(),
        "avatar_swatch=3,avatar_shape='random',avatar_seed=0".to_owned(),
        "avatar_kind='color',avatar_swatch=5,avatar_shape=NULL,avatar_seed=NULL".to_owned(),
        image.to_owned(),
        format!(
            "{image},avatar_image_center_x=0,avatar_image_center_y=1,avatar_image_scale=3,avatar_image_brightness=-50"
        ),
        format!(
            "{clear_image},avatar_kind='creature',avatar_swatch=2,avatar_shape='pill',avatar_seed=NULL"
        ),
    ] {
        set(&ok).unwrap_or_else(|e| panic!("{ok}: {e}"));
    }
    set(&format!(
        "{clear_image},avatar_kind='creature',avatar_swatch=1,avatar_shape='blob',avatar_seed=NULL"
    ))
    .unwrap();
    // What is refused: every range, and every combination.
    for bad in [
        "avatar_kind='mono'".to_owned(),
        "avatar_swatch=0".to_owned(),
        "avatar_swatch=9".to_owned(),
        "avatar_swatch=NULL".to_owned(),
        "avatar_shape='star'".to_owned(),
        "avatar_shape=NULL".to_owned(),
        // A seed goes with `random` and only with it.
        "avatar_seed=7".to_owned(),
        "avatar_shape='random'".to_owned(),
        "avatar_shape='random',avatar_seed=-1".to_owned(),
        "avatar_shape='random',avatar_seed=4294967296".to_owned(),
        // A solid colour has 5 swatches and nothing else.
        "avatar_kind='color',avatar_swatch=6,avatar_shape=NULL".to_owned(),
        "avatar_kind='color',avatar_swatch=2".to_owned(),
        "avatar_kind='color',avatar_swatch=2,avatar_shape=NULL,avatar_seed=1".to_owned(),
        // A creature has no picture.
        "avatar_image_original='o'".to_owned(),
        "avatar_image_brightness=5".to_owned(),
        // A picture has everything it needs, in range, and no swatch.
        image.replace("avatar_swatch=NULL", "avatar_swatch=1"),
        image.replace("avatar_shape=NULL", "avatar_shape='blob'"),
        image.replace("avatar_seed=NULL", "avatar_seed=1"),
        image.replace("avatar_image_original='o'", "avatar_image_original=NULL"),
        image.replace("avatar_image_thumbnail='t'", "avatar_image_thumbnail=NULL"),
        image.replace("avatar_image_thumbnail='t'", "avatar_image_thumbnail='o'"),
        image.replace(
            "avatar_image_original='o'",
            "avatar_image_original='missing'",
        ),
        image.replace("avatar_image_center_x=0.5", "avatar_image_center_x=1.01"),
        image.replace("avatar_image_center_x=0.5", "avatar_image_center_x=NULL"),
        image.replace("avatar_image_center_y=0.5", "avatar_image_center_y=-0.1"),
        image.replace("avatar_image_scale=1.5", "avatar_image_scale=0.9"),
        image.replace("avatar_image_scale=1.5", "avatar_image_scale=3.1"),
        image.replace("avatar_image_scale=1.5", "avatar_image_scale=NULL"),
        image.replace("avatar_image_brightness=10", "avatar_image_brightness=51"),
        image.replace("avatar_image_brightness=10", "avatar_image_brightness=-51"),
        image.replace("avatar_image_brightness=10", "avatar_image_brightness=NULL"),
    ] {
        assert!(set(&bad).is_err(), "{bad} was accepted");
    }
    // The activity snapshot and the history keep the same rules.
    assert!(
        conn.execute(
            "INSERT INTO pot_activity (id,owner_user,pot_id,pot_name,pot_avatar_kind,pot_avatar_swatch,pot_avatar_shape,at,kind,summary)
             VALUES ('a','alice','p','Pot','color',6,NULL,1,'created','x')",
            [],
        )
        .is_err()
    );
    assert!(
        conn.execute(
            "INSERT INTO deleted_pot_appearances (pot_id,owner_user,kind,swatch,shape,seed)
             VALUES ('p','alice','creature',3,'random',NULL)",
            [],
        )
        .is_err()
    );
    // The pictures a pot shows are not deleted under it.
    set(image).unwrap();
    assert!(conn.execute("DELETE FROM images WHERE id='o'", []).is_err());
}
