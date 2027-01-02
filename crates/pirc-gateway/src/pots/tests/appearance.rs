//! A pot's appearance (P76, `pots/appearance.rs`): the rules, what a new pot
//! gets, what a write keeps, what a deleted pot leaves, and the life of the
//! pictures an image appearance refers to.

use super::super::appearance::{self, Appearance, ImageAppearance};
use super::super::{activity, retire, store, threads};
use super::{db, input};
use crate::images::{self, Role};
use rusqlite::{Connection, params};
use serde_json::{Value, json};

/// The first bytes of a PNG whose header says `width` x `height`, padded to
/// `len` bytes.
pub(super) fn png(width: u32, height: u32, len: usize) -> Vec<u8> {
    let mut bytes = vec![0x89, b'P', b'N', b'G', 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13];
    bytes.extend_from_slice(b"IHDR");
    bytes.extend_from_slice(&width.to_be_bytes());
    bytes.extend_from_slice(&height.to_be_bytes());
    bytes.resize(len.max(bytes.len()), 0);
    bytes
}

fn original(conn: &Connection) -> String {
    images::store_role(conn, "alice", &png(1200, 800, 64), Role::Original).unwrap()
}

fn thumbnail(conn: &Connection) -> String {
    images::store_role(conn, "alice", &png(512, 512, 64), Role::Thumbnail).unwrap()
}

fn picture(original: &str, thumbnail: &str) -> Appearance {
    Appearance {
        kind: "image".into(),
        swatch: None,
        custom_color: None,
        shape: None,
        seed: None,
        image: Some(ImageAppearance {
            original: original.into(),
            thumbnail: thumbnail.into(),
            center_x: 0.4,
            center_y: 0.6,
            scale: 2.0,
            brightness: -10,
        }),
    }
}

fn look(shape: &str, swatch: i64) -> Appearance {
    Appearance::creature(swatch, shape)
}

fn input_with(name: &str, look: Option<Appearance>) -> store::PotInput {
    let mut input = input(name);
    input.profile.appearance = look;
    input
}

fn exists(conn: &Connection, image: &str) -> bool {
    conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM images WHERE id=?1)",
        [image],
        |r| r.get(0),
    )
    .unwrap()
}

fn appearance_of(conn: &Connection, pot: &str) -> Appearance {
    store::read(conn, "alice", pot)
        .unwrap()
        .input
        .profile
        .appearance
        .unwrap()
}

fn patch(revision: i64, look: Option<Appearance>) -> store::PotPatch {
    let mut profile = input("Tester").profile;
    profile.appearance = look;
    store::PotPatch {
        revision,
        profile: Some(profile),
        ..Default::default()
    }
}

#[test]
fn each_kind_has_its_own_fields_and_ranges() {
    let image = picture("o", "t");
    let with = |f: &dyn Fn(&mut Appearance)| {
        let mut a = image.clone();
        f(&mut a);
        a
    };
    let with_image = |f: &dyn Fn(&mut ImageAppearance)| {
        let mut a = image.clone();
        f(a.image.as_mut().unwrap());
        a
    };
    let color = |swatch: i64| Appearance {
        kind: "color".into(),
        swatch: Some(swatch),
        custom_color: None,
        shape: None,
        seed: None,
        image: None,
    };
    let random = |seed: Option<i64>| Appearance {
        shape: Some("random".into()),
        seed,
        ..look("blob", 3)
    };
    for ok in [
        look("blob", 1),
        look("cat", 8),
        random(Some(0)),
        random(Some(4_294_967_295)),
        color(1),
        color(5),
        image.clone(),
        with_image(&|i| (i.center_x, i.center_y, i.scale, i.brightness) = (0.0, 1.0, 3.0, 50)),
        with_image(&|i| (i.scale, i.brightness) = (1.0, -50)),
    ] {
        ok.validate()
            .unwrap_or_else(|e| panic!("{ok:?}: {}", e.message));
    }
    for (bad, message) in [
        (look("blob", 0), "swatch must be 1 to 8"),
        (look("blob", 9), "swatch must be 1 to 8"),
        (look("hexagonal", 1), "20 shape IDs"),
        (
            Appearance {
                shape: None,
                ..look("blob", 1)
            },
            "needs a shape",
        ),
        (
            Appearance {
                seed: Some(1),
                ..look("blob", 1)
            },
            "only for a random shape",
        ),
        (random(None), "needs appearance.seed"),
        (random(Some(-1)), "needs appearance.seed"),
        (random(Some(4_294_967_296)), "needs appearance.seed"),
        (color(0), "swatch must be 1 to 5"),
        (color(6), "swatch must be 1 to 5"),
        (
            Appearance {
                shape: Some("blob".into()),
                ..color(2)
            },
            "no shape",
        ),
        (
            Appearance {
                seed: Some(2),
                ..color(2)
            },
            "no seed",
        ),
        (
            Appearance {
                image: image.image.clone(),
                ..look("blob", 1)
            },
            "no image",
        ),
        (with(&|a| a.kind = "mono".into()), "kind must be"),
        (with(&|a| a.swatch = Some(1)), "no swatch"),
        (with(&|a| a.shape = Some("blob".into())), "no shape"),
        (with(&|a| a.seed = Some(1)), "no seed"),
        (with(&|a| a.image = None), "needs appearance.image"),
        (
            with_image(&|i| i.original = String::new()),
            "original and the thumbnail",
        ),
        (with_image(&|i| i.thumbnail = "o".into()), "two pictures"),
        (with_image(&|i| i.center_x = 1.01), "centerX and centerY"),
        (with_image(&|i| i.center_y = -0.01), "centerX and centerY"),
        (
            with_image(&|i| i.center_x = f64::NAN),
            "centerX and centerY",
        ),
        (with_image(&|i| i.scale = 0.99), "scale is 1 to 3"),
        (with_image(&|i| i.scale = 3.01), "scale is 1 to 3"),
        (
            with_image(&|i| i.brightness = 51),
            "brightness is -50 to 50",
        ),
        (
            with_image(&|i| i.brightness = -51),
            "brightness is -50 to 50",
        ),
    ] {
        let error = bad.validate().unwrap_err();
        assert_eq!(error.status, 400, "{bad:?}");
        assert!(
            error.message.contains(message),
            "{bad:?}: {}",
            error.message
        );
    }
}

fn own(look: Appearance, color: &str) -> Appearance {
    Appearance {
        custom_color: Some(color.to_owned()),
        ..look
    }
}

#[test]
fn a_pot_may_have_any_colour_beside_the_nearest_given_one() {
    assert!(own(look("blob", 3), "#12AB9F").validate().is_ok());
    let plain = Appearance {
        kind: "color".into(),
        shape: None,
        ..look("blob", 5)
    };
    assert!(own(plain.clone(), "#000000").validate().is_ok());
    // A swatch stays: it is what an older app shows.
    assert!(
        own(
            Appearance {
                swatch: None,
                ..plain
            },
            "#000000"
        )
        .validate()
        .is_err()
    );
    for wrong in [
        "12AB9F",
        "#12AB9",
        "#12AB9F0",
        "#12AB9G",
        "#12ab9f",
        "",
        "#12AB\u{e9}",
    ] {
        assert!(own(look("blob", 3), wrong).validate().is_err(), "{wrong:?}");
    }
    assert!(own(picture("o", "t"), "#12AB9F").validate().is_err());

    let db = db();
    let mut conn = db.lock();
    let chosen = own(look("cloud", 3), "#12AB9F");
    let pot = store::create(&mut conn, "alice", input_with("Own", Some(chosen.clone()))).unwrap();
    assert_eq!(appearance_of(&conn, &pot.id), chosen);
    assert_eq!(chosen.legacy_color(), 3);
    // It wears no given colour, so the next pot may have that one.
    let next = own(look("blob", 1), "#FFFFFF");
    let other = store::create(&mut conn, "alice", input_with("Two", Some(next))).unwrap();
    assert_eq!(
        appearance::next_creature(&conn, "alice").unwrap(),
        look("blob", 1)
    );
    // Writing a look without it, as an older app does, takes it off.
    store::update(
        &mut conn,
        "alice",
        &other.id,
        patch(other.revision, Some(look("blob", 2))),
    )
    .unwrap();
    assert_eq!(appearance_of(&conn, &other.id), look("blob", 2));
}

#[test]
fn a_group_may_have_any_colour_beside_the_nearest_given_one() {
    let db = db();
    let mut conn = db.lock();
    let a = store::create(&mut conn, "alice", input("A")).unwrap().id;
    let b = store::create(&mut conn, "alice", input("B")).unwrap().id;
    let group = |color: Option<u8>, own: Option<&str>| threads::GroupInput {
        name: "Team".into(),
        avatar_color: color,
        avatar_custom_color: own.map(str::to_owned),
        avatar_image: None,
        host_pot_id: a.clone(),
        member_pot_ids: vec![b.clone()],
        project_id: None,
    };
    // It stands beside a given colour, and is stored in capitals.
    for (color, own) in [(None, "#12ab9f"), (Some(2), "teal")] {
        assert!(threads::create_group(&conn, "alice", group(color, Some(own))).is_err());
    }
    let made = threads::create_group(&conn, "alice", group(Some(2), Some("#12ab9f"))).unwrap();
    let look = |t: &threads::Thread| (t.avatar_color, t.avatar_custom_color.clone());
    let own = (Some(2), Some("#12AB9F".to_owned()));
    assert_eq!(look(&made), own);
    assert_eq!(look(&threads::list(&conn, "alice").unwrap()[0]), own);

    let mut revision = made.revision;
    let mut change = |fields: Value| {
        let mut body = fields;
        body["revision"] = json!(revision);
        let patch = serde_json::from_value(body).unwrap();
        let changed = threads::update_group(&conn, "alice", &made.id, patch)?;
        revision = changed.revision;
        Ok::<_, crate::error::ApiError>(look(&changed))
    };
    // A change of something else leaves it.
    assert_eq!(change(json!({ "name": "Crew" })).unwrap(), own);
    // An older app's choice of a given colour, or of the members' faces,
    // takes it off.
    assert_eq!(
        change(json!({ "avatarColor": 2 })).unwrap(),
        (Some(2), None)
    );
    assert_eq!(
        change(json!({ "avatarColor": 4, "avatarCustomColor": "#FFFFFF" })).unwrap(),
        (Some(4), Some("#FFFFFF".to_owned()))
    );
    assert_eq!(
        change(json!({ "avatarColor": null })).unwrap(),
        (None, None)
    );
    assert!(change(json!({ "avatarCustomColor": "#FFFFFF" })).is_err());
}

#[test]
fn the_shapes_and_swatches_are_the_designs() {
    assert_eq!(appearance::SHAPES.len(), 20);
    assert_eq!(appearance::CREATURE_SWATCHES, 8);
    assert_eq!(appearance::COLOR_SWATCHES, 5);
}

#[test]
fn an_older_app_reads_a_colour_derived_from_the_appearance() {
    let color = |swatch: i64| Appearance {
        kind: "color".into(),
        swatch: Some(swatch),
        custom_color: None,
        shape: None,
        seed: None,
        image: None,
    };
    // A solid colour is its own swatch; a creature's 8 swatches fold onto the
    // 5; a picture reads 1.
    assert_eq!(
        (1..=5).map(|s| color(s).legacy_color()).collect::<Vec<_>>(),
        [1, 2, 3, 4, 5]
    );
    assert_eq!(
        (1..=8)
            .map(|s| look("pill", s).legacy_color())
            .collect::<Vec<_>>(),
        [1, 2, 3, 4, 5, 1, 3, 1]
    );
    assert_eq!(picture("o", "t").legacy_color(), 1);
    for swatch in 1..=8 {
        assert!((1..=5).contains(&look("cat", swatch).legacy_color()));
    }
}

#[test]
fn new_pots_take_the_next_unused_colour_and_shape() {
    let db = db();
    let mut conn = db.lock();
    let mut made = |explicit: Option<Appearance>| {
        let pot = store::create(&mut conn, "alice", input_with("Pot", explicit)).unwrap();
        (
            pot.input.profile.appearance.unwrap(),
            pot.input.profile.avatar_color.unwrap(),
        )
    };
    // Colour first.
    for swatch in 1..=8 {
        assert_eq!(made(None).0, look("blob", swatch));
    }
    // Then shape.
    assert_eq!(made(None).0, look("circle", 1));
    // An explicit look takes its combination; the next one skips it.
    assert_eq!(made(Some(look("circle", 2))).0, look("circle", 2));
    assert_eq!(made(None).0, look("circle", 3));
    // Random shapes, solid colours and pictures take no combination.
    let random = Appearance {
        shape: Some("random".into()),
        seed: Some(7),
        ..look("blob", 4)
    };
    assert_eq!(made(Some(random)).0.shape.as_deref(), Some("random"));
    assert_eq!(made(None).0, look("circle", 4));
    // Another owner's pots do not count.
    drop(conn);
    let mut conn = db.lock();
    let bob = store::create(&mut conn, "bob", input("Bob")).unwrap();
    assert_eq!(bob.input.profile.appearance.unwrap(), look("blob", 1));
}

#[test]
fn all_160_combinations_are_used_before_one_repeats() {
    let db = db();
    let conn = db.lock();
    let insert = |n: usize, swatch: i64, shape: &str| {
        conn.execute(
            "INSERT INTO pots (id,owner_user,name,avatar_swatch,avatar_shape,created_at,updated_at)
             VALUES (?1,'alice','Pot',?2,?3,1,1)",
            params![format!("p{n}"), swatch, shape],
        )
        .unwrap();
    };
    let mut n = 0;
    for shape in appearance::SHAPES {
        for swatch in 1..=appearance::CREATURE_SWATCHES {
            assert_eq!(
                appearance::next_creature(&conn, "alice").unwrap(),
                look(shape, swatch)
            );
            insert(n, swatch, shape);
            n += 1;
        }
    }
    // Every combination is taken: the least worn is reused, the first in the
    // order. Wearing the first once more moves on to the second.
    assert_eq!(
        appearance::next_creature(&conn, "alice").unwrap(),
        look("blob", 1)
    );
    insert(n, 1, "blob");
    assert_eq!(
        appearance::next_creature(&conn, "alice").unwrap(),
        look("blob", 2)
    );
}

#[test]
fn an_appearance_is_stored_and_read_back_in_every_kind() {
    let db = db();
    let mut conn = db.lock();
    let o = original(&conn);
    let t = thumbnail(&conn);
    let random = Appearance {
        shape: Some("random".into()),
        seed: Some(48),
        ..look("blob", 6)
    };
    let color = Appearance {
        kind: "color".into(),
        swatch: Some(4),
        custom_color: None,
        shape: None,
        seed: None,
        image: None,
    };
    for want in [look("ghost", 7), random, color, picture(&o, &t)] {
        let pot = store::create(&mut conn, "alice", input_with("Pot", Some(want.clone()))).unwrap();
        assert_eq!(pot.input.profile.appearance.as_ref(), Some(&want));
        assert_eq!(
            pot.input.profile.avatar_color,
            Some(want.legacy_color()),
            "{want:?}"
        );
        assert_eq!(store::read(&conn, "alice", &pot.id).unwrap(), pot);
        assert_eq!(
            store::list(&conn, "alice")
                .unwrap()
                .iter()
                .find(|p| p.id == pot.id),
            Some(&pot)
        );
    }
}

#[test]
fn a_write_without_an_appearance_keeps_the_stored_one() {
    let db = db();
    let mut conn = db.lock();
    let pot = store::create(&mut conn, "alice", input_with("Pot", Some(look("drop", 5)))).unwrap();
    // A profile without `appearance`, and a patch without a profile, keep it.
    let renamed = {
        let mut p = patch(1, None);
        p.profile.as_mut().unwrap().name = "Renamed".into();
        store::update(&mut conn, "alice", &pot.id, p).unwrap()
    };
    assert_eq!(renamed.input.profile.name, "Renamed");
    assert_eq!(appearance_of(&conn, &pot.id), look("drop", 5));
    let other = store::PotPatch {
        revision: 2,
        work: Some(pot.input.work.clone()),
        ..Default::default()
    };
    store::update(&mut conn, "alice", &pot.id, other).unwrap();
    assert_eq!(appearance_of(&conn, &pot.id), look("drop", 5));
    // A new one replaces it.
    store::update(&mut conn, "alice", &pot.id, patch(3, Some(look("cat", 2)))).unwrap();
    assert_eq!(appearance_of(&conn, &pot.id), look("cat", 2));
    // An invalid one changes nothing, and a stale revision is a conflict.
    let invalid = Appearance {
        swatch: Some(9),
        ..look("cat", 2)
    };
    assert_eq!(
        store::update(&mut conn, "alice", &pot.id, patch(4, Some(invalid)))
            .unwrap_err()
            .status,
        400
    );
    let stale = store::update(&mut conn, "alice", &pot.id, patch(2, Some(look("pot", 1))));
    assert_eq!(stale.unwrap_err().code, "revision_conflict");
    assert_eq!(appearance_of(&conn, &pot.id), look("cat", 2));
    assert_eq!(store::read(&conn, "alice", &pot.id).unwrap().revision, 4);
}

#[test]
fn an_older_app_may_still_send_avatar_fields_and_they_change_nothing() {
    let db = db();
    let mut conn = db.lock();
    let pot = store::create(
        &mut conn,
        "alice",
        input_with("Pot", Some(look("star4", 3))),
    )
    .unwrap();
    let legacy: store::PotPatch = serde_json::from_value(json!({
        "revision": 1,
        "profile": { "name": "Pot", "avatarColor": 5, "avatarImage": "img-old", "personality": "" }
    }))
    .unwrap();
    let after = store::update(&mut conn, "alice", &pot.id, legacy).unwrap();
    assert_eq!(after.input.profile.appearance, Some(look("star4", 3)));
    assert_eq!(after.input.profile.avatar_color, Some(3));
    // The colour an older app sends is still range checked.
    let bad: store::PotPatch = serde_json::from_value(json!({
        "revision": 2, "profile": { "name": "Pot", "avatarColor": 6 }
    }))
    .unwrap();
    assert_eq!(
        store::update(&mut conn, "alice", &pot.id, bad)
            .unwrap_err()
            .status,
        400
    );
}

#[test]
fn pictures_are_the_owners_and_uploaded_for_their_part() {
    let db = db();
    let mut conn = db.lock();
    let o = original(&conn);
    let t = thumbnail(&conn);
    let bobs = images::store_role(&conn, "bob", &png(100, 100, 32), Role::Original).unwrap();
    let avatar = images::store(&conn, "alice", &png(64, 64, 32)).unwrap();
    for (bad, message) in [
        (picture(&bobs, &t), "Upload the picture first"),
        (picture("img-missing", &t), "Upload the picture first"),
        (picture(&o, &o), "two pictures"),
        (picture(&t, &o), "not uploaded as the original"),
        (picture(&avatar, &t), "not uploaded as the original"),
        (picture(&o, &avatar), "not uploaded as the thumbnail"),
    ] {
        let error = store::create(&mut conn, "alice", input_with("Pot", Some(bad))).unwrap_err();
        assert_eq!(error.status, 400);
        assert!(error.message.contains(message), "{}", error.message);
    }
    // Nothing was created, and the uploads stay for another try.
    assert!(store::list(&conn, "alice").unwrap().is_empty());
    assert!(exists(&conn, &o) && exists(&conn, &t));
    // A picture an avatar (a group's or the user's) names is of the other role.
    assert!(images::require_owned(&conn, "alice", &o).is_err());
    assert!(images::require_owned(&conn, "alice", &avatar).is_ok());
}

#[test]
fn replacing_removing_and_saving_again_never_leak_or_wrongly_delete_a_picture() {
    let db = db();
    let mut conn = db.lock();
    let (o1, t1) = (original(&conn), thumbnail(&conn));
    let pot = store::create(
        &mut conn,
        "alice",
        input_with("Pot", Some(picture(&o1, &t1))),
    )
    .unwrap();
    // The same save again, and a new composition of the same pictures: both
    // stay.
    let mut moved = picture(&o1, &t1);
    moved.image.as_mut().unwrap().scale = 2.5;
    store::update(
        &mut conn,
        "alice",
        &pot.id,
        patch(1, Some(picture(&o1, &t1))),
    )
    .unwrap();
    store::update(&mut conn, "alice", &pot.id, patch(2, Some(moved.clone()))).unwrap();
    assert!(exists(&conn, &o1) && exists(&conn, &t1));
    // A new thumbnail (the composition changed) releases only the old one.
    let t2 = thumbnail(&conn);
    store::update(
        &mut conn,
        "alice",
        &pot.id,
        patch(3, Some(picture(&o1, &t2))),
    )
    .unwrap();
    assert!(exists(&conn, &o1) && !exists(&conn, &t1) && exists(&conn, &t2));
    // A new picture releases both old ones.
    let (o3, t3) = (original(&conn), thumbnail(&conn));
    store::update(
        &mut conn,
        "alice",
        &pot.id,
        patch(4, Some(picture(&o3, &t3))),
    )
    .unwrap();
    assert!(!exists(&conn, &o1) && !exists(&conn, &t2));
    assert!(exists(&conn, &o3) && exists(&conn, &t3));
    // A failed save (a stale revision, an invalid look) deletes nothing and
    // releases nothing.
    let (o4, t4) = (original(&conn), thumbnail(&conn));
    assert!(
        store::update(
            &mut conn,
            "alice",
            &pot.id,
            patch(1, Some(picture(&o4, &t4)))
        )
        .is_err()
    );
    let invalid = Appearance {
        kind: "color".into(),
        swatch: Some(9),
        ..look("blob", 1)
    };
    assert!(store::update(&mut conn, "alice", &pot.id, patch(5, Some(invalid))).is_err());
    assert!(exists(&conn, &o3) && exists(&conn, &t3) && exists(&conn, &o4) && exists(&conn, &t4));
    // A save without an appearance keeps the pictures.
    store::update(&mut conn, "alice", &pot.id, patch(5, None)).unwrap();
    assert!(exists(&conn, &o3) && exists(&conn, &t3));
    // Back to a creature: removal releases both.
    store::update(&mut conn, "alice", &pot.id, patch(6, Some(look("pot", 2)))).unwrap();
    assert!(!exists(&conn, &o3) && !exists(&conn, &t3));
    // The uploads of the cancelled edit are no pot's; they stay until the
    // sweep.
    assert!(exists(&conn, &o4) && exists(&conn, &t4));
}

#[test]
fn a_picture_a_second_pot_or_a_group_still_shows_is_not_deleted() {
    let db = db();
    let mut conn = db.lock();
    let (o, t) = (original(&conn), thumbnail(&conn));
    let a = store::create(&mut conn, "alice", input_with("A", Some(picture(&o, &t)))).unwrap();
    let b = store::create(&mut conn, "alice", input_with("B", Some(picture(&o, &t)))).unwrap();
    // A's change releases nothing: B shows the same pictures.
    store::update(&mut conn, "alice", &a.id, patch(1, Some(look("blob", 1)))).unwrap();
    assert!(exists(&conn, &o) && exists(&conn, &t));
    // The last one to go takes them.
    store::update(&mut conn, "alice", &b.id, patch(1, Some(look("blob", 2)))).unwrap();
    assert!(!exists(&conn, &o) && !exists(&conn, &t));
    // A user profile that names a picture keeps it (an avatar, as before).
    let avatar = images::store(&conn, "alice", &png(64, 64, 32)).unwrap();
    conn.execute(
        "INSERT INTO user_profiles(owner_user,display_name,avatar_image,updated_at) VALUES('alice','A',?1,0)",
        [&avatar],
    )
    .unwrap();
    images::release(&conn, Some(&avatar)).unwrap();
    assert!(exists(&conn, &avatar));
}

#[test]
fn uploads_nothing_refers_to_go_after_a_day_and_only_those() {
    let db = db();
    let mut conn = db.lock();
    let (o, t) = (original(&conn), thumbnail(&conn));
    let pot = store::create(&mut conn, "alice", input_with("A", Some(picture(&o, &t)))).unwrap();
    let (lost_o, lost_t) = (original(&conn), thumbnail(&conn));
    let avatar = images::store(&conn, "alice", &png(64, 64, 32)).unwrap();
    let now = crate::util::now_ms();
    // Not yet: an upload waits for its save.
    assert_eq!(images::sweep(&conn, now).unwrap(), 0);
    assert_eq!(
        images::sweep(&conn, now + images::UNUSED_GRACE_MS - 60_000).unwrap(),
        0
    );
    // After a day the cancelled edit's pictures and the unused avatar go; the
    // pot's stay.
    assert_eq!(
        images::sweep(&conn, now + images::UNUSED_GRACE_MS + 60_000).unwrap(),
        3
    );
    assert!(exists(&conn, &o) && exists(&conn, &t));
    assert!(!exists(&conn, &lost_o) && !exists(&conn, &lost_t) && !exists(&conn, &avatar));
    assert_eq!(appearance_of(&conn, &pot.id), picture(&o, &t));
}

#[test]
fn the_activity_log_snapshots_the_look_and_a_picture_reads_as_the_default_creature() {
    let db = db();
    let mut conn = db.lock();
    let (o, t) = (original(&conn), thumbnail(&conn));
    let a = store::create(
        &mut conn,
        "alice",
        input_with("Ghost", Some(look("ghost", 7))),
    )
    .unwrap();
    let b = store::create(&mut conn, "alice", input_with("Pic", Some(picture(&o, &t)))).unwrap();
    let query = activity::Query::default();
    let rows = activity::list(&conn, "alice", &query).unwrap().activity;
    let of = |pot: &str| {
        rows.iter()
            .find(|r| r.pot_id.as_deref() == Some(pot))
            .unwrap()
    };
    assert_eq!(of(&a.id).pot_appearance, Some(look("ghost", 7)));
    assert_eq!(of(&a.id).pot_avatar_color, Some(3));
    assert_eq!(of(&b.id).pot_appearance, Some(look("blob", 1)));
    let json = serde_json::to_value(of(&a.id)).unwrap();
    assert_eq!(json["potAppearance"]["shape"], "ghost");
    assert_eq!(json["potAvatarColor"], 3);
    // A later change leaves the older rows as they were.
    store::update(&mut conn, "alice", &a.id, patch(1, Some(look("cat", 1)))).unwrap();
    let rows = activity::list(&conn, "alice", &query).unwrap().activity;
    let shapes: Vec<(String, String)> = rows
        .iter()
        .filter(|r| r.pot_id.as_deref() == Some(a.id.as_str()))
        .map(|r| {
            (
                r.kind.clone(),
                r.pot_appearance.as_ref().unwrap().shape.clone().unwrap(),
            )
        })
        .collect();
    assert_eq!(
        shapes,
        [
            ("updated".to_owned(), "cat".to_owned()),
            ("created".to_owned(), "ghost".to_owned())
        ]
    );
}

fn post_as(conn: &Connection, thread: &str, pot: &str, seq: i64) {
    conn.execute(
        "INSERT INTO messages(id,thread_id,seq,author_kind,author_id,body,created_at)
         VALUES(?1,?2,?3,'pot',?4,'Hello',?3)",
        params![format!("m-{thread}-{seq}"), thread, seq, pot],
    )
    .unwrap();
    conn.execute(
        "UPDATE threads SET last_seq=?2 WHERE id=?1",
        params![thread, seq],
    )
    .unwrap();
}

fn delete(conn: &mut Connection, pot: &str) {
    let revision = store::read(conn, "alice", pot).unwrap().revision;
    retire::retire(
        conn,
        "alice",
        pot,
        retire::Retire {
            mode: retire::Mode::Delete,
            revision,
            targets: vec![],
        },
    )
    .unwrap();
}

#[test]
fn a_deleted_pot_keeps_its_name_and_look_for_its_history() {
    let db = db();
    let mut conn = db.lock();
    let random = Appearance {
        shape: Some("random".into()),
        seed: Some(11),
        custom_color: Some("#12AB9F".into()),
        ..look("blob", 6)
    };
    let a = store::create(&mut conn, "alice", input_with("Rnd", Some(random.clone()))).unwrap();
    let direct = threads::direct(&conn, "alice", &a.id).unwrap();
    post_as(&conn, &direct.id, &a.id, 1);
    // While it exists its look is the pot's own: nothing is copied to the
    // message.
    let live = threads::messages(&conn, "alice", &direct.id, None).unwrap();
    assert_eq!(live[0].author_appearance, None);
    assert_eq!(
        threads::get(&conn, "alice", &direct.id)
            .unwrap()
            .deleted_pot_appearance,
        None
    );

    delete(&mut conn, &a.id);
    let messages = threads::messages(&conn, "alice", &direct.id, None).unwrap();
    assert_eq!(messages[0].author_name.as_deref(), Some("Rnd"));
    assert_eq!(messages[0].author_appearance.as_ref(), Some(&random));
    let json = serde_json::to_value(&messages[0]).unwrap();
    assert_eq!(json["authorAppearance"]["seed"], 11);
    // The list summary and the thread row.
    let thread = threads::get(&conn, "alice", &direct.id).unwrap();
    assert_eq!(thread.deleted_pot_appearance.as_ref(), Some(&random));
    let last = thread.last_message.unwrap();
    assert_eq!(last.author_name, "Rnd");
    assert_eq!(last.author_appearance.as_ref(), Some(&random));
    assert_eq!(
        threads::list(&conn, "alice").unwrap()[0].deleted_pot_appearance,
        Some(random.clone())
    );
    // The activity rows say the same.
    let rows = activity::list(&conn, "alice", &activity::Query::default())
        .unwrap()
        .activity;
    assert!(
        rows.iter()
            .all(|r| r.pot_appearance.as_ref() == Some(&random))
    );
    assert_eq!(rows[0].pot_id, None);
    // The retention that removes the thread removes the retained look.
    let later = crate::util::now_ms() + 91 * 86_400_000;
    assert_eq!(retire::sweep(&conn, later).unwrap(), 1);
    let kept: i64 = conn
        .query_row("SELECT count(*) FROM deleted_pot_appearances", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(kept, 0);
}

#[test]
fn a_deleted_pots_picture_falls_back_to_the_default_creature_and_is_released() {
    let db = db();
    let mut conn = db.lock();
    let (o, t) = (original(&conn), thumbnail(&conn));
    let pic = store::create(&mut conn, "alice", input_with("Pic", Some(picture(&o, &t)))).unwrap();
    let color = Appearance {
        kind: "color".into(),
        swatch: Some(3),
        custom_color: None,
        shape: None,
        seed: None,
        image: None,
    };
    let solid =
        store::create(&mut conn, "alice", input_with("Solid", Some(color.clone()))).unwrap();
    let (dp, ds) = (
        threads::direct(&conn, "alice", &pic.id).unwrap(),
        threads::direct(&conn, "alice", &solid.id).unwrap(),
    );
    post_as(&conn, &dp.id, &pic.id, 1);
    post_as(&conn, &ds.id, &solid.id, 1);
    delete(&mut conn, &pic.id);
    delete(&mut conn, &solid.id);
    let author = |thread: &str| {
        threads::messages(&conn, "alice", thread, None).unwrap()[0]
            .author_appearance
            .clone()
    };
    assert_eq!(author(&dp.id), Some(look("blob", 1)));
    // A solid colour is kept as it was.
    assert_eq!(author(&ds.id), Some(color));
    assert!(!exists(&conn, &o) && !exists(&conn, &t));
    // No retained row names a picture.
    let columns: Vec<String> = conn
        .prepare("SELECT name FROM pragma_table_info('deleted_pot_appearances')")
        .unwrap()
        .query_map([], |r| r.get(0))
        .unwrap()
        .collect::<Result<_, _>>()
        .unwrap();
    assert!(columns.iter().all(|c| !c.contains("image")));
}

#[test]
fn deleting_a_pot_keeps_a_picture_another_pot_still_shows() {
    let db = db();
    let mut conn = db.lock();
    let (o, t) = (original(&conn), thumbnail(&conn));
    let a = store::create(&mut conn, "alice", input_with("A", Some(picture(&o, &t)))).unwrap();
    let b = store::create(&mut conn, "alice", input_with("B", Some(picture(&o, &t)))).unwrap();
    delete(&mut conn, &a.id);
    assert!(exists(&conn, &o) && exists(&conn, &t));
    delete(&mut conn, &b.id);
    assert!(!exists(&conn, &o) && !exists(&conn, &t));
}

#[test]
fn archiving_and_restoring_keep_the_appearance_and_its_pictures() {
    let db = db();
    let mut conn = db.lock();
    let (o, t) = (original(&conn), thumbnail(&conn));
    let pot = store::create(&mut conn, "alice", input_with("A", Some(picture(&o, &t)))).unwrap();
    let archived = retire::retire(
        &mut conn,
        "alice",
        &pot.id,
        retire::Retire {
            mode: retire::Mode::Archive,
            revision: 1,
            targets: vec![],
        },
    )
    .unwrap();
    assert_eq!(
        archived.result["pot"]["profile"]["appearance"]["kind"],
        "image"
    );
    assert!(exists(&conn, &o) && exists(&conn, &t));
    store::set_state(&mut conn, "alice", &pot.id, 2, store::PotState::Paused).unwrap();
    assert_eq!(appearance_of(&conn, &pot.id), picture(&o, &t));
}

mod http {
    use super::super::super::appearance::SHAPES;
    use super::{Value, json, png};
    use crate::test_support::{app_with_models, call, upload};

    fn app() -> (crate::app::AppState, tempfile::TempDir) {
        let (app, dir) = app_with_models(json!({
            "oauth:openai-codex": { "api": "anthropic-messages", "baseUrl": "https://api.anthropic.com",
                "models": [{ "id": "claude-fable-5" }, { "id": "claude-opus-5" }] },
            "work-openai": { "api": "openai-responses", "baseUrl": "https://api.openai.com/v1",
                "apiKey": "k", "models": [{ "id": "gpt-5" }] }
        }));
        super::super::db_setup(&app.db.lock());
        (app, dir)
    }

    fn body(appearance: Option<Value>) -> Value {
        let mut body = serde_json::to_value(super::super::input("Tester")).unwrap();
        body["confirmCombination"] = json!(true);
        body["profile"] = json!({ "name": "Tester", "personality": "" });
        if let Some(appearance) = appearance {
            body["profile"]["appearance"] = appearance;
        }
        body
    }

    #[tokio::test]
    async fn the_pots_feature_is_version_2() {
        let (app, _dir) = app();
        let (status, caps) =
            call(&app, "GET", "/api/capabilities", Some("alice"), None, None).await;
        assert_eq!(status, 200);
        assert_eq!(caps["features"]["pots"]["version"], 2);
        assert_eq!(caps["apiVersion"], 2);
    }

    #[tokio::test]
    async fn pots_carry_an_appearance_and_a_derived_colour_and_keep_it_across_saves() {
        let (app, _dir) = app();
        let (status, created) = call(
            &app,
            "POST",
            "/api/pots",
            Some("alice"),
            None,
            Some(body(None)),
        )
        .await;
        assert_eq!(status, 201, "{created}");
        let profile = &created["pot"]["profile"];
        assert_eq!(
            profile["appearance"],
            json!({ "kind": "creature", "swatch": 1, "shape": "blob" })
        );
        assert_eq!(profile["avatarColor"], 1);
        assert!(profile.get("avatarImage").is_none());
        let id = created["pot"]["id"].as_str().unwrap();
        // The next pot takes the next colour; an older app's save with only a
        // colour changes nothing.
        let (_, second) = call(
            &app,
            "POST",
            "/api/pots",
            Some("alice"),
            None,
            Some(body(None)),
        )
        .await;
        assert_eq!(second["pot"]["profile"]["appearance"]["swatch"], 2);
        let (status, saved) = call(
            &app,
            "PATCH",
            &format!("/api/pots/{id}"),
            Some("alice"),
            None,
            Some(json!({ "revision": 1, "profile": { "name": "Renamed", "avatarColor": 4 } })),
        )
        .await;
        assert_eq!(status, 200, "{saved}");
        assert_eq!(saved["pot"]["profile"]["name"], "Renamed");
        assert_eq!(saved["pot"]["profile"]["appearance"]["swatch"], 1);
        assert_eq!(saved["pot"]["profile"]["avatarColor"], 1);
        // A new appearance, then a stale one, which answers the conflict.
        let (status, saved) = call(
            &app,
            "PATCH",
            &format!("/api/pots/{id}"),
            Some("alice"),
            None,
            Some(
                json!({ "revision": 2, "profile": { "name": "Renamed", "appearance":
                { "kind": "color", "swatch": 5 } } }),
            ),
        )
        .await;
        assert_eq!(status, 200, "{saved}");
        assert_eq!(saved["pot"]["profile"]["avatarColor"], 5);
        let (status, stale) = call(
            &app,
            "PATCH",
            &format!("/api/pots/{id}"),
            Some("alice"),
            None,
            Some(
                json!({ "revision": 2, "profile": { "name": "Renamed", "appearance":
                { "kind": "color", "swatch": 2 } } }),
            ),
        )
        .await;
        assert_eq!(status, 409, "{stale}");
        assert_eq!(stale["error"]["code"], "revision_conflict");
        let (_, read) = call(
            &app,
            "GET",
            &format!("/api/pots/{id}"),
            Some("alice"),
            None,
            None,
        )
        .await;
        assert_eq!(read["pot"]["profile"]["appearance"]["swatch"], 5);
    }

    #[tokio::test]
    async fn an_invalid_appearance_is_refused_with_its_reason() {
        let (app, _dir) = app();
        for (appearance, message) in [
            (
                json!({ "kind": "creature", "swatch": 9, "shape": "blob" }),
                "swatch must be 1 to 8",
            ),
            (
                json!({ "kind": "creature", "swatch": 1, "shape": "star" }),
                "20 shape IDs",
            ),
            (
                json!({ "kind": "creature", "swatch": 1, "shape": "random" }),
                "needs appearance.seed",
            ),
            (
                json!({ "kind": "color", "swatch": 6 }),
                "swatch must be 1 to 5",
            ),
            (json!({ "kind": "image" }), "needs appearance.image"),
            (
                json!({ "kind": "image", "image": { "original": "a", "thumbnail": "b",
                "centerX": 0.5, "centerY": 0.5, "scale": 4, "brightness": 0 } }),
                "scale is 1 to 3",
            ),
            (
                json!({ "kind": "image", "image": { "original": "img_unknown", "thumbnail": "b",
                "centerX": 0.5, "centerY": 0.5, "scale": 1, "brightness": 0 } }),
                "Upload the picture first",
            ),
        ] {
            let (status, error) = call(
                &app,
                "POST",
                "/api/pots",
                Some("alice"),
                None,
                Some(body(Some(appearance.clone()))),
            )
            .await;
            assert_eq!(status, 400, "{appearance}: {error}");
            let text = error["error"]["message"].as_str().unwrap_or_default();
            assert!(text.contains(message), "{appearance}: {error}");
        }
        let (_, listed) = call(&app, "GET", "/api/pots", Some("alice"), None, None).await;
        assert!(listed["pots"].as_array().unwrap().is_empty());
        assert_eq!(SHAPES.len(), 20);
    }

    #[tokio::test]
    async fn pictures_are_uploaded_by_role_and_an_image_pot_uses_them() {
        let (app, _dir) = app();
        let (status, original) = upload(
            &app,
            "/api/images?role=original",
            "alice",
            png(4096, 3000, 1000),
        )
        .await;
        assert_eq!(status, 201, "{original}");
        let (status, thumb) = upload(
            &app,
            "/api/images?role=thumbnail",
            "alice",
            png(512, 512, 1000),
        )
        .await;
        assert_eq!(status, 201, "{thumb}");
        let appearance = json!({ "kind": "image", "image": {
            "original": original["imageId"], "thumbnail": thumb["imageId"],
            "centerX": 0.25, "centerY": 0.75, "scale": 1.5, "brightness": -20 } });
        let (status, created) = call(
            &app,
            "POST",
            "/api/pots",
            Some("alice"),
            None,
            Some(body(Some(appearance.clone()))),
        )
        .await;
        assert_eq!(status, 201, "{created}");
        assert_eq!(created["pot"]["profile"]["appearance"], appearance);
        assert_eq!(created["pot"]["profile"]["avatarColor"], 1);
        // Another owner cannot use them.
        let (status, error) = call(
            &app,
            "POST",
            "/api/pots",
            Some("bob"),
            None,
            Some(body(Some(appearance))),
        )
        .await;
        assert_eq!(status, 400, "{error}");
        // A role the endpoint does not know, and the checks of each role.
        for (path, bytes, status) in [
            ("/api/images?role=banner", png(10, 10, 100), 400),
            ("/api/images?role=original", png(4097, 10, 100), 400),
            ("/api/images?role=original", png(10, 4097, 100), 400),
            ("/api/images?role=original", png(0, 10, 100), 400),
            ("/api/images?role=original", b"GIF89a".to_vec(), 400),
            (
                "/api/images?role=original",
                png(100, 100, 8 * 1024 * 1024 + 1),
                413,
            ),
            ("/api/images?role=thumbnail", png(511, 512, 100), 400),
            ("/api/images?role=thumbnail", png(512, 513, 100), 400),
            (
                "/api/images?role=thumbnail",
                png(512, 512, 2 * 1024 * 1024 + 1),
                413,
            ),
            ("/api/images", png(512, 512, 1024 * 1024 + 1), 413),
        ] {
            let (got, error) = upload(&app, path, "alice", bytes).await;
            assert_eq!(got, status, "{path}: {error}");
        }
        // Without a role it is the avatar upload of old.
        let (status, _) = upload(&app, "/api/images", "alice", png(5000, 5000, 100)).await;
        assert_eq!(status, 201);
    }
}
