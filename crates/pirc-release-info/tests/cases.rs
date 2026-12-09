//! Runs the shared cases in `fixtures/release-info/cases.json`. The Dart tests
//! in `packages/pirc_client` and the script tests read the same file, so a case
//! added there is checked by every implementation.

use std::path::PathBuf;

use pirc_release_info::{
    Component, ErrorCode, Freshness, GithubRelease, IndexAcceptance, OfferContext, Range,
    ReleaseFacts, ReleaseIndex, Timestamp, Version, accept_index, evaluate_offers,
    matching_advisories, parse_index, parse_release_file, staleness,
};
use serde_json::{Value, json};

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/release-info")
}

fn load(path: &str) -> Value {
    let text = std::fs::read_to_string(fixtures().join(path)).expect(path);
    serde_json::from_str(&text).expect(path)
}

fn cases() -> Value {
    load("cases.json")
}

fn list<'a>(value: &'a Value, key: &str) -> &'a [Value] {
    value[key]
        .as_array()
        .unwrap_or_else(|| panic!("{key} is not a list"))
}

fn name(case: &Value) -> &str {
    case["name"].as_str().unwrap()
}

fn ts(text: &str) -> Timestamp {
    Timestamp::parse(text).unwrap_or_else(|error| panic!("{error}"))
}

fn v(text: &str) -> Version {
    Version::parse(text).unwrap_or_else(|error| panic!("{error}"))
}

/// `set` and `remove` edits of a parse case: dotted paths, list segments are
/// numbers and the next free index appends, a null value removes the field.
fn edit(document: &mut Value, case: &Value) {
    if let Some(set) = case["set"].as_object() {
        for (path, value) in set {
            set_path(document, path, value.clone());
        }
    }
    for path in case["remove"].as_array().into_iter().flatten() {
        set_path(document, path.as_str().unwrap(), Value::Null);
    }
}

fn set_path(root: &mut Value, path: &str, value: Value) {
    let segments: Vec<&str> = path.split('.').collect();
    let (last, parents) = segments.split_last().unwrap();
    let mut node = root;
    for segment in parents {
        node = match node {
            Value::Array(items) => &mut items[segment.parse::<usize>().unwrap()],
            Value::Object(map) => map.get_mut(*segment).unwrap_or_else(|| panic!("{path}")),
            _ => panic!("{path}"),
        };
    }
    match node {
        Value::Array(items) => {
            let at: usize = last.parse().unwrap();
            if at == items.len() {
                items.push(value);
            } else {
                items[at] = value;
            }
        }
        Value::Object(map) => {
            if value.is_null() {
                map.remove(*last);
            } else {
                map.insert((*last).to_string(), value);
            }
        }
        _ => panic!("{path}"),
    }
}

fn document_text(case: &Value) -> String {
    if let Some(text) = case["text"].as_str() {
        return text.to_string();
    }
    let documents = &cases()["documents"];
    let mut document = load(
        documents[case["document"].as_str().unwrap()]
            .as_str()
            .unwrap(),
    );
    edit(&mut document, case);
    document.to_string()
}

fn strings(value: &Value) -> Vec<String> {
    value
        .as_array()
        .unwrap()
        .iter()
        .map(|item| item.as_str().unwrap().to_string())
        .collect()
}

#[test]
fn parse_cases() {
    for case in list(&cases(), "parse") {
        let text = document_text(case);
        let expect = &case["expect"];
        let label = name(case);
        if case["document"] == "index" {
            match parse_index(&text) {
                Ok(parsed) => {
                    assert_eq!(
                        expect["ok"], true,
                        "{label}: accepted but an error was expected"
                    );
                    assert_eq!(
                        parsed.needs_newer_version,
                        expect["needsNewerVersion"].as_bool().unwrap(),
                        "{label}: needsNewerVersion"
                    );
                    assert_eq!(
                        parsed.index.releases.len() as u64,
                        expect["releases"],
                        "{label}"
                    );
                    assert_eq!(
                        parsed.index.advisories.len() as u64,
                        expect["advisories"],
                        "{label}"
                    );
                    for (advisory, want) in parsed
                        .index
                        .advisories
                        .iter()
                        .zip(expect["advisoryList"].as_array().into_iter().flatten())
                    {
                        let got = json!({
                            "id": advisory.id,
                            "kind": advisory.kind.as_str(),
                            "action": advisory.action.as_str(),
                            "state": advisory.state.as_str(),
                            "components": advisory.components.iter().map(Component::as_str).collect::<Vec<_>>(),
                        });
                        assert_eq!(&got, want, "{label}");
                    }
                }
                Err(error) => {
                    assert_eq!(
                        expect["error"].as_str(),
                        Some(error.code.as_str()),
                        "{label}: {error}"
                    );
                }
            }
        } else {
            match parse_release_file(&text) {
                Ok(file) => {
                    assert_eq!(
                        expect["ok"], true,
                        "{label}: accepted but an error was expected"
                    );
                    assert_eq!(
                        file.version.to_string(),
                        expect["version"].as_str().unwrap(),
                        "{label}"
                    );
                    assert_eq!(
                        file.chromium_minimum,
                        expect["chromiumMinimum"].as_str().unwrap(),
                        "{label}"
                    );
                    assert_eq!(file.assets.len() as u64, expect["assets"], "{label}");
                    assert_eq!(file.images.len() as u64, expect["images"], "{label}");
                    let rewrites: Vec<String> = file
                        .rewrites
                        .iter()
                        .map(|rewrite| format!("{rewrite:?}").to_lowercase())
                        .collect();
                    assert_eq!(rewrites, strings(&expect["rewrites"]), "{label}");
                }
                Err(error) => {
                    assert_eq!(
                        expect["error"].as_str(),
                        Some(error.code.as_str()),
                        "{label}: {error}"
                    );
                }
            }
        }
    }
}

#[test]
fn timestamp_cases() {
    let cases = cases();
    for pair in list(&cases["timestamps"], "valid") {
        let text = pair[0].as_str().unwrap();
        assert_eq!(ts(text).unix(), pair[1].as_i64().unwrap(), "{text}");
    }
    for text in list(&cases["timestamps"], "invalid") {
        let text = text.as_str().unwrap();
        assert!(
            Timestamp::parse(text).is_err(),
            "`{text}` should be refused"
        );
    }
}

#[test]
fn precedence_cases() {
    let cases = cases();
    let precedence = &cases["precedence"];
    let ordered = strings(&precedence["ordered"]);
    for (position, low) in ordered.iter().enumerate() {
        for high in &ordered[position + 1..] {
            assert!(v(low) < v(high), "{low} < {high}");
            assert!(v(high) > v(low), "{high} > {low}");
        }
    }
    for pair in list(precedence, "equal") {
        let pair = strings(pair);
        assert_eq!(v(&pair[0]), v(&pair[1]), "{} == {}", pair[0], pair[1]);
    }
    for text in strings(&precedence["valid"]) {
        assert!(Version::parse(&text).is_ok(), "`{text}` should be accepted");
    }
    for text in strings(&precedence["invalid"]) {
        assert!(Version::parse(&text).is_err(), "`{text}` should be refused");
    }
    for (text, flag) in precedence["prerelease"].as_object().unwrap() {
        assert_eq!(v(text).is_prerelease(), flag.as_bool().unwrap(), "{text}");
    }
}

#[test]
fn range_cases() {
    for case in list(&cases(), "ranges") {
        let range = Range {
            from: case["from"].as_str().map(v),
            before: case["before"].as_str().map(v),
        };
        let version = case["version"].as_str().unwrap();
        assert_eq!(
            range.contains(&v(version)),
            case["affected"].as_bool().unwrap(),
            "{case}"
        );
    }
}

const DEFAULT_PUBLISHED: &str = "2026-12-20T07:40:00Z";

fn localized(text: &str) -> Value {
    json!({ "en": text })
}

/// A short advisory with defaults filled in.
fn expand_advisory(short: &Value) -> Value {
    let mut advisory = json!({
        "kind": "security",
        "severity": "high",
        "affected": [],
        "publishedAt": DEFAULT_PUBLISHED,
        "title": localized(short["id"].as_str().unwrap()),
        "summary": localized(short["id"].as_str().unwrap()),
        "action": "update",
        "state": "active",
    });
    let fields = advisory.as_object_mut().unwrap();
    for (key, value) in short.as_object().unwrap() {
        fields.insert(key.clone(), value.clone());
    }
    advisory
}

fn expand_release(row: &Value) -> Value {
    let version = row["version"].as_str().unwrap();
    json!({
        "version": version,
        "tag": format!("v{version}"),
        "publishedAt": row["publishedAt"],
        "status": row["status"].as_str().unwrap_or("supported"),
        "prerelease": row["prerelease"].as_bool().unwrap_or(false),
        "summary": localized(version),
    })
}

fn expand_index(updated_at: &str, releases: &[Value], advisories: &[Value]) -> ReleaseIndex {
    let text = json!({
        "format": 1,
        "updatedAt": updated_at,
        "releases": releases.iter().map(expand_release).collect::<Vec<_>>(),
        "advisories": advisories.iter().map(expand_advisory).collect::<Vec<_>>(),
    })
    .to_string();
    parse_index(&text)
        .unwrap_or_else(|error| panic!("{error}"))
        .index
}

fn components(value: &Value) -> Vec<Component> {
    strings(value)
        .iter()
        .map(|name| Component::parse(name))
        .collect()
}

#[test]
fn advisory_cases() {
    for case in list(&cases(), "advisories") {
        let index = expand_index(DEFAULT_PUBLISHED, &[], list(case, "advisories"));
        let found: Vec<String> = matching_advisories(
            &index,
            &components(&case["components"]),
            &v(case["version"].as_str().unwrap()),
        )
        .iter()
        .map(|advisory| advisory.id.clone())
        .collect();
        assert_eq!(found, strings(&case["expect"]), "{}", name(case));
    }
}

fn facts_for(row: &Value) -> Option<ReleaseFacts> {
    if row["noFacts"].as_bool() == Some(true) {
        return None;
    }
    let version = row["version"].as_str().unwrap();
    let mut file = load("release/valid.json");
    let fields = file.as_object_mut().unwrap();
    fields.insert("version".into(), json!(version));
    fields.insert("tag".into(), json!(format!("v{version}")));
    fields.insert(
        "url".into(),
        json!(format!(
            "https://github.com/mozufu/pirc/releases/tag/v{version}"
        )),
    );
    for (key, value) in row["file"].as_object().into_iter().flatten() {
        fields.insert(key.clone(), value.clone());
    }
    let file = parse_release_file(&file.to_string()).ok()?;
    let github = &row["github"];
    Some(ReleaseFacts {
        tag: format!("v{version}"),
        file,
        github: GithubRelease {
            immutable: github["immutable"].as_bool().unwrap_or(true),
            prerelease: github["prerelease"]
                .as_bool()
                .unwrap_or_else(|| row["prerelease"].as_bool().unwrap_or(false)),
            published_at: ts(github["publishedAt"]
                .as_str()
                .unwrap_or_else(|| row["publishedAt"].as_str().unwrap())),
        },
    })
}

#[test]
fn offer_cases() {
    for case in list(&cases(), "offers") {
        let label = name(case);
        let rows = list(case, "releases");
        let index = expand_index(
            DEFAULT_PUBLISHED,
            rows,
            case["advisories"].as_array().map_or(&[][..], Vec::as_slice),
        );
        let facts: Vec<ReleaseFacts> = rows.iter().filter_map(facts_for).collect();
        let installed = v(case["installed"].as_str().unwrap());
        let component_list = if case["components"].is_null() {
            vec![Component::Gateway, Component::Node]
        } else {
            components(&case["components"])
        };
        let context = OfferContext {
            installed: &installed,
            components: &component_list,
            allow_prereleases: case["allowPrereleases"].as_bool().unwrap(),
            now: ts(case["now"].as_str().unwrap()),
            last_good_check: case["lastGoodCheck"].as_str().map(ts),
        };
        let offers = evaluate_offers(&index, &facts, &context);
        let expect = &case["expect"];
        assert_eq!(
            offers.install_allowed,
            expect["installAllowed"].as_bool().unwrap(),
            "{label}"
        );
        let offered: Vec<String> = offers
            .offered()
            .map(|offer| offer.version.to_string())
            .collect();
        assert_eq!(offered, strings(&expect["offered"]), "{label}: offered");
        let waiting: Vec<Value> = offers
            .waiting()
            .map(|offer| json!({ "version": offer.version.to_string(), "readyAt": offer.ready_at.to_rfc3339() }))
            .collect();
        assert_eq!(Value::Array(waiting), expect["waiting"], "{label}: waiting");
        let refused: Vec<Value> = offers
            .refused
            .iter()
            .map(|refused| json!({ "version": refused.version.to_string(), "reason": refused.reason.as_str() }))
            .collect();
        assert_eq!(Value::Array(refused), expect["refused"], "{label}: refused");
    }
}

#[test]
fn rollback_cases() {
    for case in list(&cases(), "rollback") {
        let label = name(case);
        let index_of = |side: &Value| {
            expand_index(
                side["updatedAt"].as_str().unwrap(),
                &[],
                list(side, "advisories"),
            )
        };
        let kept = (!case["kept"].is_null()).then(|| index_of(&case["kept"]));
        let result = accept_index(kept.as_ref(), index_of(&case["fetched"]));
        let expect = &case["expect"];
        match result {
            IndexAcceptance::IgnoredOlder => {
                assert_eq!(expect["result"], "ignored_older", "{label}")
            }
            IndexAcceptance::Accepted(index) => {
                assert_eq!(expect["result"], "accepted", "{label}");
                assert_eq!(
                    index.updated_at.to_rfc3339(),
                    expect["updatedAt"].as_str().unwrap(),
                    "{label}"
                );
                let advisories: Vec<Value> = index
                    .advisories
                    .iter()
                    .map(|advisory| json!({ "id": advisory.id, "state": advisory.state.as_str() }))
                    .collect();
                assert_eq!(Value::Array(advisories), expect["advisories"], "{label}");
            }
        }
    }
}

#[test]
fn staleness_cases() {
    for case in list(&cases(), "staleness") {
        let got = staleness(
            case["lastGoodCheck"].as_str().map(ts),
            ts(case["now"].as_str().unwrap()),
        );
        let freshness = match got.freshness {
            Freshness::NoData => "no_data",
            Freshness::Current => "current",
            Freshness::Stale => "stale",
        };
        assert_eq!(
            freshness,
            case["expect"]["freshness"].as_str().unwrap(),
            "{}",
            name(case)
        );
        assert_eq!(
            got.install_allowed,
            case["expect"]["installAllowed"].as_bool().unwrap(),
            "{}",
            name(case)
        );
    }
}

#[test]
fn every_error_code_the_cases_expect_exists() {
    let known = [
        ErrorCode::InvalidJson,
        ErrorCode::UnsupportedFormat,
        ErrorCode::InvalidField,
        ErrorCode::UnknownField,
        ErrorCode::ForeignUrl,
        ErrorCode::DuplicateVersion,
        ErrorCode::DuplicateAdvisory,
    ]
    .map(ErrorCode::as_str);
    for case in list(&cases(), "parse") {
        if let Some(code) = case["expect"]["error"].as_str() {
            assert!(known.contains(&code), "{}: {code}", name(case));
        }
    }
}
