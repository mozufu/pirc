//! Which release an update may install, decided from what the updater read
//! on GitHub itself (P22, P28): the index entry, the Releases API answer and
//! the release file. The rules are `pirc_release_info::evaluate_offers`, as
//! for the Gateway's offers; the updater asks only about the one version the
//! owner named, and takes nothing from the Gateway.

use pirc_release_info::{
    Asset, Component, OfferContext, ReleaseFacts, ReleaseFile, ReleaseIndex, ReleaseStatus,
    Timestamp, Version, VersionOffer, evaluate_offers, updater_components,
};

use crate::images::{ImageRef, gateway_name, node_name, updater_name, web_name};

/// The owner's request.
pub struct Request<'a> {
    pub installed: &'a Version,
    pub wanted: &'a Version,
    /// `--prereleases`: a staged version may be installed (P52).
    pub allow_prereleases: bool,
    /// `--now`: install inside the waiting period (P54).
    pub inside_waiting_period: bool,
    pub now: Timestamp,
    /// Where the release images must come from.
    pub registry: &'a str,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Target {
    pub version: Version,
    pub gateway: ImageRef,
    pub node: ImageRef,
    /// The release's Web image, for an install that runs the `web` service.
    pub web: Option<ImageRef>,
    /// The release's updater, which the updater installs after the plan
    /// (never in it); none when the release lists no updater image.
    pub updater: Option<ImageRef>,
    pub published_at: Timestamp,
    /// The waiting period this release has (48 hours, 24 for a security fix).
    pub wait_hours: i64,
    /// The waiting period was not over and `--now` was given.
    pub early: bool,
    /// The release's migration rewrites node transcripts or uploads, so the
    /// snapshot copies them (P51).
    pub rewrites: bool,
}

/// The tag of `wanted` in the index, to fetch its release.
pub fn tag_of<'a>(index: &'a ReleaseIndex, wanted: &Version) -> Result<&'a str, String> {
    index
        .releases
        .iter()
        .find(|entry| entry.version == *wanted)
        .map(|entry| entry.tag.as_str())
        .ok_or_else(|| format!("{wanted} is not in the release index"))
}

/// The images of `request.wanted` for a Compose install. With `web`, the
/// install runs the `web` service, and a release that lists no Web image is
/// refused: a digest is needed for every service the install runs (P47).
pub fn choose(
    index: &ReleaseIndex,
    facts: Option<ReleaseFacts>,
    request: &Request<'_>,
    web: bool,
) -> Result<Target, String> {
    let (offer, file) = checked(index, facts, request, updater_components(web))?;
    let wanted = request.wanted;
    let image = |name: String| -> Result<ImageRef, String> {
        let listed = file
            .images
            .iter()
            .find(|image| image.name == name)
            .ok_or_else(|| format!("the release file of {wanted} lists no image {name}"))?;
        ImageRef::new(&listed.name, &listed.digest)
    };
    Ok(Target {
        version: wanted.clone(),
        gateway: image(gateway_name(request.registry))?,
        node: image(node_name(request.registry))?,
        web: web
            .then(|| {
                image(web_name(request.registry))
                    .map_err(|problem| format!("{problem}, which this install's web service needs"))
            })
            .transpose()?,
        updater: image(updater_name(request.registry)).ok(),
        published_at: offer.published_at,
        wait_hours: offer.wait_hours,
        early: !offer.ready,
        rewrites: !file.rewrites.is_empty(),
    })
}

/// What a native install updates to: the archive for its platform.
#[derive(Debug, PartialEq, Eq)]
pub struct NativeTarget {
    pub version: Version,
    pub archive: Asset,
    pub published_at: Timestamp,
    pub wait_hours: i64,
    pub early: bool,
    pub rewrites: bool,
}

/// As [`choose`], for a native install on `platform`: the release file must
/// list the archive `pirc-v<version>-<target>.tar.gz` for it.
pub fn choose_native(
    index: &ReleaseIndex,
    facts: Option<ReleaseFacts>,
    request: &Request<'_>,
    platform: &str,
) -> Result<NativeTarget, String> {
    // A native install serves no Web app (`PIRC_WEB_IMAGE` is Compose's).
    let (offer, file) = checked(index, facts, request, updater_components(false))?;
    let wanted = request.wanted;
    let prefix = format!("pirc-v{wanted}-");
    let archive = file
        .assets
        .iter()
        .find(|asset| {
            asset.platform == platform
                && asset.name.starts_with(&prefix)
                && asset.name.ends_with(".tar.gz")
        })
        .cloned()
        .ok_or_else(|| format!("the release file of {wanted} lists no archive for {platform}"))?;
    Ok(NativeTarget {
        version: wanted.clone(),
        archive,
        published_at: offer.published_at,
        wait_hours: offer.wait_hours,
        early: !offer.ready,
        rewrites: !file.rewrites.is_empty(),
    })
}

/// The checks both kinds share: the index entry, the release and the
/// waiting period of an install that runs `components`. Returns the offer and
/// the release file.
fn checked(
    index: &ReleaseIndex,
    facts: Option<ReleaseFacts>,
    request: &Request<'_>,
    components: &[Component],
) -> Result<(VersionOffer, ReleaseFile), String> {
    let wanted = request.wanted;
    let entry = index
        .releases
        .iter()
        .find(|entry| entry.version == *wanted)
        .ok_or_else(|| format!("{wanted} is not in the release index"))?;
    match &entry.status {
        ReleaseStatus::Supported | ReleaseStatus::Deprecated => {}
        ReleaseStatus::Withdrawn => return Err(format!("{wanted} was withdrawn")),
        ReleaseStatus::Unknown(status) => {
            return Err(format!(
                "{wanted} has the status `{status}`, which this updater does not know"
            ));
        }
    }
    if wanted <= request.installed {
        return Err(format!(
            "{wanted} is not newer than the installed {}",
            request.installed
        ));
    }
    let facts = facts.ok_or_else(|| {
        format!(
            "GitHub has no usable release for {wanted}: no release, or its pirc-release.json \
             is missing or does not match GitHub's digest"
        )
    })?;
    let file = facts.file.clone();
    let offers = evaluate_offers(
        index,
        &[facts],
        &OfferContext {
            installed: request.installed,
            components,
            allow_prereleases: request.allow_prereleases,
            now: request.now,
            // The updater has just read everything itself.
            last_good_check: Some(request.now),
        },
    );
    if let Some(refused) = offers
        .refused
        .iter()
        .find(|refused| refused.version == *wanted)
    {
        return Err(format!(
            "{wanted} is refused: {}",
            refused.reason.as_str().replace('_', " ")
        ));
    }
    let offer = offers
        .versions
        .into_iter()
        .find(|offer| offer.version == *wanted)
        .ok_or_else(|| {
            format!("{wanted} is a pre-release: pass --prereleases to install it (P52)")
        })?;
    if !offer.ready && !request.inside_waiting_period {
        let hours = request.now.seconds_since(offer.published_at) / 3600;
        return Err(format!(
            "{wanted} was published {hours} hours ago; updates wait {} hours, until {}, so a \
             mistaken release can be withdrawn. Pass --now to install it anyway.",
            offer.wait_hours,
            offer.ready_at.to_rfc3339()
        ));
    }
    Ok((offer, file))
}

#[cfg(test)]
mod tests {
    use pirc_release_info::{GithubRelease, parse_index, parse_release_file};

    use super::*;

    const GATEWAY: &str = "sha256:1111111111111111111111111111111111111111111111111111111111111111";
    const NODE: &str = "sha256:2222222222222222222222222222222222222222222222222222222222222222";
    const WEB: &str = "sha256:5555555555555555555555555555555555555555555555555555555555555555";
    const PUBLISHED: &str = "2026-12-01T00:00:00Z";

    fn index(version: &str, status: &str) -> ReleaseIndex {
        let prerelease = version.contains('-');
        parse_index(&format!(
            r#"{{"format":1,"updatedAt":"2026-12-01T00:00:00Z","releases":[{{"version":"{version}","tag":"v{version}","publishedAt":"{PUBLISHED}","status":"{status}","prerelease":{prerelease},"summary":{{"en":"x"}}}}],"advisories":[]}}"#
        ))
        .unwrap()
        .index
    }

    fn facts(version: &str, immutable: bool, images: &str) -> Option<ReleaseFacts> {
        facts_with(version, immutable, images, "[]")
    }

    fn facts_with(
        version: &str,
        immutable: bool,
        images: &str,
        assets: &str,
    ) -> Option<ReleaseFacts> {
        let file = parse_release_file(&format!(
            r#"{{"format":1,"version":"{version}","tag":"v{version}","commit":"0123456789abcdef0123456789abcdef01234567","url":"https://github.com/mozufu/pirc/releases/tag/v{version}","apiVersion":2,"nodeProtocol":17,"schema":{{"gateway":{{"target":1,"from":[1]}},"node":{{"target":1,"from":[1]}}}},"rewrites":[],"chromiumMinimum":"131.0.6778.0","assets":{assets},"images":{images}}}"#
        ))
        .unwrap();
        Some(ReleaseFacts {
            tag: format!("v{version}"),
            file,
            github: GithubRelease {
                immutable,
                prerelease: version.contains('-'),
                published_at: Timestamp::parse(PUBLISHED).unwrap(),
            },
        })
    }

    fn images(registry: &str) -> String {
        format!(
            r#"[{{"name":"{registry}/pirc-gateway","digest":"{GATEWAY}"}},{{"name":"{registry}/pirc-node","digest":"{NODE}"}}]"#
        )
    }

    fn at(hours_after_publishing: i64) -> Timestamp {
        Timestamp::parse(PUBLISHED)
            .unwrap()
            .plus_hours(hours_after_publishing)
    }

    fn ask<'a>(installed: &'a Version, wanted: &'a Version, now: Timestamp) -> Request<'a> {
        Request {
            installed,
            wanted,
            allow_prereleases: false,
            inside_waiting_period: false,
            now,
            registry: "ghcr.io/mozufu",
        }
    }

    fn v(text: &str) -> Version {
        Version::parse(text).unwrap()
    }

    #[test]
    fn a_ready_release_gives_its_two_images() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let target = choose(
            &index("0.11.1", "supported"),
            facts("0.11.1", true, &images("ghcr.io/mozufu")),
            &ask(&installed, &wanted, at(49)),
            false,
        )
        .unwrap();
        assert_eq!(target.gateway.digest, GATEWAY);
        assert_eq!(target.node.name, "ghcr.io/mozufu/pirc-node");
        assert_eq!(target.web, None);
        assert!(!target.early);
    }

    #[test]
    fn an_install_with_the_web_service_takes_the_web_image_too() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let index = index("0.11.1", "supported");
        let listed = format!(
            r#"[{{"name":"ghcr.io/mozufu/pirc-gateway","digest":"{GATEWAY}"}},{{"name":"ghcr.io/mozufu/pirc-node","digest":"{NODE}"}},{{"name":"ghcr.io/mozufu/pirc-web","digest":"{WEB}"}}]"#
        );
        let request = ask(&installed, &wanted, at(49));
        let with = || facts("0.11.1", true, &listed);
        let target = choose(&index, with(), &request, true).unwrap();
        assert_eq!(
            target.web.unwrap().to_string(),
            format!("ghcr.io/mozufu/pirc-web@{WEB}")
        );
        // An install without the service leaves the image alone.
        assert_eq!(choose(&index, with(), &request, false).unwrap().web, None);
        // A release without one is refused only for the install that runs it.
        let without = || facts("0.11.1", true, &images("ghcr.io/mozufu"));
        let error = choose(&index, without(), &request, true).unwrap_err();
        assert!(
            error.contains("lists no image ghcr.io/mozufu/pirc-web")
                && error.contains("web service"),
            "{error}"
        );
        assert!(choose(&index, without(), &request, false).is_ok());
    }

    #[test]
    fn the_waiting_period_needs_now() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let index = index("0.11.1", "supported");
        let facts = || facts("0.11.1", true, &images("ghcr.io/mozufu"));
        let error = choose(&index, facts(), &ask(&installed, &wanted, at(5)), false).unwrap_err();
        assert!(error.contains("published 5 hours ago"), "{error}");
        let mut request = ask(&installed, &wanted, at(5));
        request.inside_waiting_period = true;
        assert!(choose(&index, facts(), &request, false).unwrap().early);
    }

    /// An index of `0.11.1` with one advisory of `kind` for `component`, which
    /// it fixes.
    fn advised(kind: &str, component: &str) -> ReleaseIndex {
        advised_until(kind, component, "0.11.1", r#""fixedIn":"0.11.1","#)
    }

    /// As [`advised`], for versions below `before`; `fixed` is the advisory's
    /// `fixedIn` member, or nothing.
    fn advised_until(kind: &str, component: &str, before: &str, fixed: &str) -> ReleaseIndex {
        parse_index(&format!(
            r#"{{"format":1,"updatedAt":"2026-12-01T00:00:00Z","releases":[{{"version":"0.11.1","tag":"v0.11.1","publishedAt":"{PUBLISHED}","status":"supported","prerelease":false,"summary":{{"en":"x"}}}}],"advisories":[{{"id":"PIRC-2026-0001","kind":"{kind}","severity":"high","components":["{component}"],"affected":[{{"before":"{before}"}}],{fixed}"publishedAt":"{PUBLISHED}","title":{{"en":"x"}},"summary":{{"en":"x"}},"action":"update","state":"active"}}]}}"#
        ))
        .unwrap()
        .index
    }

    #[test]
    fn a_web_security_fix_waits_24_hours_only_with_the_web_service() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let listed = format!(
            r#"[{{"name":"ghcr.io/mozufu/pirc-gateway","digest":"{GATEWAY}"}},{{"name":"ghcr.io/mozufu/pirc-node","digest":"{NODE}"}},{{"name":"ghcr.io/mozufu/pirc-web","digest":"{WEB}"}}]"#
        );
        let facts = || facts("0.11.1", true, &listed);
        let security = advised("security", "app-web");
        let after = |hours| ask(&installed, &wanted, at(hours));

        let target = choose(&security, facts(), &after(25), true).unwrap();
        assert_eq!((target.wait_hours, target.early), (24, false));
        let error = choose(&security, facts(), &after(23), true).unwrap_err();
        assert!(error.contains("updates wait 24 hours"), "{error}");
        // Without the service the install does not run the Web app.
        let error = choose(&security, facts(), &after(25), false).unwrap_err();
        assert!(error.contains("updates wait 48 hours"), "{error}");
        // Only a security advisory shortens the wait.
        let bug = advised("bug", "app-web");
        let error = choose(&bug, facts(), &after(25), true).unwrap_err();
        assert!(error.contains("updates wait 48 hours"), "{error}");
        // Nor does one for an app the install does not serve.
        let android = advised("security", "app-android");
        let error = choose(&android, facts(), &after(25), true).unwrap_err();
        assert!(error.contains("updates wait 48 hours"), "{error}");
        // The chat node's counts too.
        let chat = advised("security", "chat");
        assert_eq!(
            choose(&chat, facts(), &after(25), false)
                .unwrap()
                .wait_hours,
            24
        );
        // The Gateway's counts with or without the service.
        let gateway = advised("security", "gateway");
        for web in [false, true] {
            let target = choose(&gateway, facts(), &after(25), web).unwrap();
            assert_eq!(target.wait_hours, 24);
        }
    }

    /// Whether or not a coding node is connected: the updater cannot know, and
    /// it updates coding nodes too.
    #[test]
    fn a_coding_node_security_fix_waits_24_hours() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let listed = format!(
            r#"[{{"name":"ghcr.io/mozufu/pirc-gateway","digest":"{GATEWAY}"}},{{"name":"ghcr.io/mozufu/pirc-node","digest":"{NODE}"}},{{"name":"ghcr.io/mozufu/pirc-web","digest":"{WEB}"}}]"#
        );
        let sha = "3".repeat(64);
        let assets = format!(
            r#"[{{"name":"pirc-v0.11.1-linux-x86_64.tar.gz","platform":"linux-x86_64","sha256":"{sha}","size":42}}]"#
        );
        let facts = || facts_with("0.11.1", true, &listed, &assets);
        let after = |hours| ask(&installed, &wanted, at(hours));
        let node = advised("security", "node");
        for web in [false, true] {
            let target = choose(&node, facts(), &after(25), web).unwrap();
            assert_eq!((target.wait_hours, target.early), (24, false), "web {web}");
            let error = choose(&node, facts(), &after(23), web).unwrap_err();
            assert!(error.contains("updates wait 24 hours"), "{error}");
        }
        let target = choose_native(&node, facts(), &after(25), "linux-x86_64").unwrap();
        assert_eq!((target.wait_hours, target.early), (24, false));

        let kept = [
            advised("bug", "node"),
            // The release is affected itself: fixed later, or not yet.
            advised_until("security", "node", "0.11.2", r#""fixedIn":"0.11.2","#),
            advised_until("security", "node", "0.11.2", ""),
            advised("security", "app-android"),
            advised("security", "app-macos"),
        ];
        for index in kept {
            for web in [false, true] {
                let error = choose(&index, facts(), &after(25), web).unwrap_err();
                assert!(error.contains("updates wait 48 hours"), "{error}");
            }
            let error = choose_native(&index, facts(), &after(25), "linux-x86_64").unwrap_err();
            assert!(error.contains("updates wait 48 hours"), "{error}");
        }
    }

    #[test]
    fn refusals() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let good = || facts("0.11.1", true, &images("ghcr.io/mozufu"));
        let now = at(49);
        let cases = [
            (index("0.11.1", "withdrawn"), good(), "withdrawn"),
            (
                index("0.11.2", "supported"),
                good(),
                "not in the release index",
            ),
            (index("0.11.1", "supported"), None, "no usable release"),
            (
                index("0.11.1", "supported"),
                facts("0.11.1", false, &images("ghcr.io/mozufu")),
                "not immutable",
            ),
            (
                index("0.11.1", "supported"),
                facts("0.11.1", true, "[]"),
                "lists no image",
            ),
            (
                index("0.11.1", "supported"),
                facts("0.11.1", true, &images("ghcr.io/someone")),
                "lists no image",
            ),
        ];
        for (index, facts, expected) in cases {
            let error = choose(&index, facts, &ask(&installed, &wanted, now), false).unwrap_err();
            assert!(error.contains(expected), "{error} (expected {expected})");
        }
        let older = v("0.11.1");
        let error = choose(
            &index("0.11.1", "supported"),
            good(),
            &ask(&older, &wanted, now),
            false,
        )
        .unwrap_err();
        assert!(error.contains("not newer"), "{error}");
    }

    #[test]
    fn a_prerelease_needs_the_flag() {
        let (installed, wanted) = (v("0.11.0-dev.1"), v("0.11.0-dev.2"));
        let index = index("0.11.0-dev.2", "supported");
        let facts = || facts("0.11.0-dev.2", true, &images("ghcr.io/mozufu"));
        let error = choose(&index, facts(), &ask(&installed, &wanted, at(49)), false).unwrap_err();
        assert!(error.contains("--prereleases"), "{error}");
        let mut request = ask(&installed, &wanted, at(49));
        request.allow_prereleases = true;
        assert!(choose(&index, facts(), &request, false).is_ok());
    }

    #[test]
    fn a_native_install_takes_the_archive_for_its_platform() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let sha = "3".repeat(64);
        let assets = format!(
            r#"[{{"name":"pirc-v0.11.1-linux-x86_64.tar.gz","platform":"linux-x86_64","sha256":"{sha}","size":42}},{{"name":"pirc-web-v0.11.1.tar.gz","platform":"web","sha256":"{sha}","size":7}}]"#
        );
        let index = index("0.11.1", "supported");
        // A release without images still updates a native install (P47).
        let target = choose_native(
            &index,
            facts_with("0.11.1", true, "[]", &assets),
            &ask(&installed, &wanted, at(49)),
            "linux-x86_64",
        )
        .unwrap();
        assert_eq!(target.archive.name, "pirc-v0.11.1-linux-x86_64.tar.gz");
        assert_eq!(target.archive.size, 42);
        let error = choose_native(
            &index,
            facts_with("0.11.1", true, "[]", &assets),
            &ask(&installed, &wanted, at(49)),
            "macos-arm64",
        )
        .unwrap_err();
        assert!(error.contains("no archive for macos-arm64"), "{error}");
    }

    #[test]
    fn a_native_install_never_takes_the_macos_app() {
        let (installed, wanted) = (v("0.11.0"), v("0.11.1"));
        let sha = "3".repeat(64);
        let app = format!(
            r#"{{"name":"pirc-app-v0.11.1-macos-arm64.zip","platform":"macos-app","sha256":"{sha}","size":9}}"#
        );
        let index = index("0.11.1", "supported");
        let choose = |assets: &str| {
            choose_native(
                &index,
                facts_with("0.11.1", true, "[]", assets),
                &ask(&installed, &wanted, at(49)),
                "macos-arm64",
            )
        };
        let error = choose(&format!("[{app}]")).unwrap_err();
        assert!(error.contains("no archive for macos-arm64"), "{error}");
        // Listed first, it is still passed over for the archive.
        let target = choose(&format!(
            r#"[{app},{{"name":"pirc-v0.11.1-darwin-arm64.tar.gz","platform":"macos-arm64","sha256":"{sha}","size":42}}]"#
        ))
        .unwrap();
        assert_eq!(target.archive.name, "pirc-v0.11.1-darwin-arm64.tar.gz");
    }
}
