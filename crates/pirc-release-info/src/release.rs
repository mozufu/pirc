//! The release file (`pirc-release.json`, an asset of an immutable GitHub
//! Release), read strictly: it never changes after publication, so a field this
//! reader does not know is a refusal, not something to skip. It is read only
//! for versions newer than the reader, which can carry a newer `format`.

use std::collections::BTreeSet;

use serde::Deserialize;
use serde_json::Value;

use crate::error::{ErrorCode, ParseError};
use crate::index::check_format;
use crate::url::check_release_url;
use crate::version::Version;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SchemaPath {
    pub target: u32,
    /// Schema numbers an update can start from.
    pub from: Vec<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rewrite {
    Transcripts,
    Uploads,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Asset {
    pub name: String,
    pub platform: String,
    /// Lower-case hex.
    pub sha256: String,
    pub size: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Image {
    pub name: String,
    /// `sha256:` and lower-case hex.
    pub digest: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReleaseFile {
    pub version: Version,
    pub tag: String,
    pub commit: String,
    pub url: String,
    pub api_version: u32,
    pub node_protocol: u32,
    pub gateway_schema: SchemaPath,
    pub node_schema: SchemaPath,
    /// State files the update's migration rewrites, so that its snapshot copies
    /// them (P51).
    pub rewrites: Vec<Rewrite>,
    /// The oldest host Chromium the node starts (P53).
    pub chromium_minimum: String,
    pub assets: Vec<Asset>,
    /// Any list, empty included (P47).
    pub images: Vec<Image>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct RawFile {
    #[allow(dead_code)]
    format: u32,
    version: String,
    tag: String,
    commit: String,
    url: String,
    api_version: u32,
    node_protocol: u32,
    schema: RawSchema,
    #[serde(default)]
    rewrites: Vec<RawRewrite>,
    chromium_minimum: String,
    assets: Vec<RawAsset>,
    images: Vec<RawImage>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawSchema {
    gateway: RawSchemaPath,
    node: RawSchemaPath,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawSchemaPath {
    target: u32,
    from: Vec<u32>,
}

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum RawRewrite {
    Transcripts,
    Uploads,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawAsset {
    name: String,
    platform: String,
    sha256: String,
    size: u64,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawImage {
    name: String,
    digest: String,
}

fn is_lower_hex(text: &str, lengths: &[usize]) -> bool {
    lengths.contains(&text.len())
        && text
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// A Chromium version: one to four dot-separated numbers.
fn is_chromium_version(text: &str) -> bool {
    let parts: Vec<&str> = text.split('.').collect();
    (1..=4).contains(&parts.len())
        && parts.iter().all(|part| {
            !part.is_empty()
                && part.len() <= 9
                && part.bytes().all(|b| b.is_ascii_digit())
                && (part.len() == 1 || !part.starts_with('0'))
        })
}

/// Reads and checks a release file: the format, every field, the URL rule and
/// the shape of every hash.
pub fn parse_release_file(text: &str) -> Result<ReleaseFile, ParseError> {
    let value: Value = serde_json::from_str(text)
        .map_err(|error| ParseError::new(ErrorCode::InvalidJson, error.to_string()))?;
    if !value.is_object() {
        return Err(ParseError::field("the release file must be an object"));
    }
    // The format comes first: a newer format may add fields this reader would
    // otherwise report as unknown.
    check_format(&value)?;
    let raw: RawFile = serde_json::from_value(value).map_err(|error| {
        let message = error.to_string();
        let code = if message.starts_with("unknown field") {
            ErrorCode::UnknownField
        } else {
            ErrorCode::InvalidField
        };
        ParseError::new(code, message)
    })?;

    let version = Version::parse(&raw.version).map_err(ParseError::field)?;
    if raw.tag != format!("v{}", raw.version) {
        return Err(ParseError::field(format!("tag must be v{}", raw.version)));
    }
    check_release_url(&raw.url, &raw.tag)?;
    if !is_lower_hex(&raw.commit, &[40, 64]) {
        return Err(ParseError::field(
            "commit must be a lower-case hex commit id",
        ));
    }
    if !is_chromium_version(&raw.chromium_minimum) {
        return Err(ParseError::field(
            "chromiumMinimum must be a Chromium version like 131.0.6778.0",
        ));
    }
    let mut names = BTreeSet::new();
    let mut assets = Vec::new();
    for asset in raw.assets {
        if asset.name.is_empty() || asset.platform.is_empty() {
            return Err(ParseError::field("an asset needs a name and a platform"));
        }
        if !is_lower_hex(&asset.sha256, &[64]) {
            return Err(ParseError::field(format!(
                "asset {} sha256 must be 64 lower-case hex digits",
                asset.name
            )));
        }
        if !names.insert(asset.name.clone()) {
            return Err(ParseError::field(format!(
                "asset {} is listed twice",
                asset.name
            )));
        }
        assets.push(Asset {
            name: asset.name,
            platform: asset.platform,
            sha256: asset.sha256,
            size: asset.size,
        });
    }
    let mut images = Vec::new();
    for image in raw.images {
        let valid_digest = image
            .digest
            .strip_prefix("sha256:")
            .is_some_and(|hex| is_lower_hex(hex, &[64]));
        if image.name.is_empty() || !valid_digest {
            return Err(ParseError::field(format!(
                "image {} needs a name and a sha256:<64 hex digits> digest",
                image.name
            )));
        }
        images.push(Image {
            name: image.name,
            digest: image.digest,
        });
    }
    let path = |raw: RawSchemaPath| SchemaPath {
        target: raw.target,
        from: raw.from,
    };
    Ok(ReleaseFile {
        version,
        tag: raw.tag,
        commit: raw.commit,
        url: raw.url,
        api_version: raw.api_version,
        node_protocol: raw.node_protocol,
        gateway_schema: path(raw.schema.gateway),
        node_schema: path(raw.schema.node),
        rewrites: raw
            .rewrites
            .into_iter()
            .map(|rewrite| match rewrite {
                RawRewrite::Transcripts => Rewrite::Transcripts,
                RawRewrite::Uploads => Rewrite::Uploads,
            })
            .collect(),
        chromium_minimum: raw.chromium_minimum,
        assets,
        images,
    })
}
