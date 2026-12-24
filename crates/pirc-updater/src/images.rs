//! `pirc-images.env`, the only file the updater writes in the install (P46):
//! the images `compose.yaml` runs, each as `<name>@sha256:<digest>`. An update
//! replaces the Gateway, Node and Web images and keeps the updater's own, which
//! is never part of an update (step 6a). An install without the `web` service
//! has no Web line. Comments and blank lines are allowed; anything else is
//! refused, so the file can never carry another setting into `docker compose`.

use std::fmt;

pub const FILE: &str = "pirc-images.env";
/// The images before the last update or rollback.
pub const PREVIOUS: &str = "pirc-images.env.previous";
const GATEWAY_VAR: &str = "PIRC_GATEWAY_IMAGE";
const NODE_VAR: &str = "PIRC_NODE_IMAGE";
pub const WEB_VAR: &str = "PIRC_WEB_IMAGE";
const UPDATER_VAR: &str = "PIRC_UPDATER_IMAGE";

/// An image by digest, never by tag.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ImageRef {
    pub name: String,
    /// `sha256:` and 64 lower-case hex digits.
    pub digest: String,
}

impl ImageRef {
    pub fn new(name: &str, digest: &str) -> Result<Self, String> {
        let name_ok = !name.is_empty()
            && !name.starts_with(['-', '.', '/'])
            && name
                .bytes()
                .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b"._-/:".contains(&b));
        if !name_ok {
            return Err(format!("`{name}` is not an image name"));
        }
        if !is_digest(digest) {
            return Err(format!(
                "`{digest}` is not a digest (sha256: and 64 hex digits)"
            ));
        }
        Ok(Self {
            name: name.to_owned(),
            digest: digest.to_owned(),
        })
    }

    pub fn parse(text: &str) -> Result<Self, String> {
        let (name, digest) = text
            .split_once('@')
            .ok_or_else(|| format!("`{text}` is not <name>@sha256:<digest>"))?;
        Self::new(name, digest)
    }
}

impl fmt::Display for ImageRef {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}@{}", self.name, self.digest)
    }
}

pub fn is_digest(text: &str) -> bool {
    text.strip_prefix("sha256:").is_some_and(|hex| {
        hex.len() == 64
            && hex
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
    })
}

/// The images of a Compose install.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Images {
    pub gateway: ImageRef,
    pub node: ImageRef,
    /// The Web client's, in an install with the `web` service. An install made
    /// before that service, or without it, has none (compose.rs).
    pub web: Option<ImageRef>,
    pub updater: ImageRef,
}

impl Images {
    pub fn parse(text: &str) -> Result<Self, String> {
        let (mut gateway, mut node, mut web, mut updater) = (None, None, None, None);
        for (number, line) in text.lines().enumerate() {
            let line = line.trim();
            if line.is_empty() || line.starts_with('#') {
                continue;
            }
            let at = |reason: String| format!("line {}: {reason}", number + 1);
            let (key, value) = line
                .split_once('=')
                .ok_or_else(|| at("not NAME=value".to_owned()))?;
            let slot = match key {
                GATEWAY_VAR => &mut gateway,
                NODE_VAR => &mut node,
                WEB_VAR => &mut web,
                UPDATER_VAR => &mut updater,
                _ => {
                    return Err(at(format!(
                        "`{key}` does not belong here; only {GATEWAY_VAR}, {NODE_VAR}, \
                         {WEB_VAR} and {UPDATER_VAR}"
                    )));
                }
            };
            if slot.is_some() {
                return Err(at(format!("{key} is set twice")));
            }
            *slot = Some(ImageRef::parse(value).map_err(at)?);
        }
        Ok(Self {
            gateway: gateway.ok_or_else(|| format!("{GATEWAY_VAR} is not set"))?,
            node: node.ok_or_else(|| format!("{NODE_VAR} is not set"))?,
            web,
            updater: updater.ok_or_else(|| format!("{UPDATER_VAR} is not set"))?,
        })
    }

    /// The file's text, with `comment` as its first line.
    pub fn render(&self, comment: &str) -> String {
        let web = self
            .web
            .as_ref()
            .map_or_else(String::new, |web| format!("{WEB_VAR}={web}\n"));
        format!(
            "# {comment}\n{GATEWAY_VAR}={}\n{NODE_VAR}={}\n{web}{UPDATER_VAR}={}\n",
            self.gateway, self.node, self.updater
        )
    }

    /// The services an update recreates, in order, each with its image. `web`
    /// comes last: a new Web client is served only once the new Gateway runs.
    pub fn services(&self) -> Vec<(&'static str, &ImageRef)> {
        let mut services = vec![("gateway", &self.gateway), ("chat", &self.node)];
        if let Some(web) = &self.web {
            services.push(("web", web));
        }
        services
    }

    /// The images come from `registry` under their release names.
    pub fn check_names(&self, registry: &str) -> Result<(), String> {
        let web = self.web.as_ref().map(|web| (web, web_name(registry)));
        for (image, expected) in [
            (&self.gateway, gateway_name(registry)),
            (&self.node, node_name(registry)),
            (&self.updater, updater_name(registry)),
        ]
        .into_iter()
        .chain(web)
        {
            if image.name != expected {
                return Err(format!(
                    "{FILE} names {}, not {expected}: the updater replaces only the release images",
                    image.name
                ));
            }
        }
        Ok(())
    }
}

pub fn gateway_name(registry: &str) -> String {
    format!("{registry}/pirc-gateway")
}

pub fn node_name(registry: &str) -> String {
    format!("{registry}/pirc-node")
}

pub fn web_name(registry: &str) -> String {
    format!("{registry}/pirc-web")
}

pub fn updater_name(registry: &str) -> String {
    format!("{registry}/pirc-updater")
}

#[cfg(test)]
mod tests {
    use super::*;

    const D1: &str = "sha256:1111111111111111111111111111111111111111111111111111111111111111";
    const D2: &str = "sha256:2222222222222222222222222222222222222222222222222222222222222222";
    const D3: &str = "sha256:3333333333333333333333333333333333333333333333333333333333333333";

    const D4: &str = "sha256:4444444444444444444444444444444444444444444444444444444444444444";

    #[test]
    fn reads_and_writes_four_images() {
        let text = format!(
            "# a comment\n\nPIRC_GATEWAY_IMAGE=ghcr.io/mozufu/pirc-gateway@{D1}\n  PIRC_NODE_IMAGE=ghcr.io/mozufu/pirc-node@{D2}\nPIRC_WEB_IMAGE=ghcr.io/mozufu/pirc-web@{D4}\nPIRC_UPDATER_IMAGE=ghcr.io/mozufu/pirc-updater@{D3}\n"
        );
        let images = Images::parse(&text).unwrap();
        assert_eq!(images.gateway.digest, D1);
        assert_eq!(images.node.name, "ghcr.io/mozufu/pirc-node");
        assert_eq!(images.web.as_ref().unwrap().digest, D4);
        let services: Vec<_> = images.services().iter().map(|(name, _)| *name).collect();
        assert_eq!(services, ["gateway", "chat", "web"]);
        images.check_names("ghcr.io/mozufu").unwrap();
        assert!(images.check_names("127.0.0.1:5000").is_err());
        assert_eq!(Images::parse(&images.render("x")).unwrap(), images);
        let other = Images {
            web: Some(ImageRef::new("docker.io/library/nginx", D4).unwrap()),
            ..images
        };
        assert!(other.check_names("ghcr.io/mozufu").is_err());
    }

    #[test]
    fn an_install_without_the_web_service_has_no_web_line() {
        let text = format!(
            "PIRC_GATEWAY_IMAGE=ghcr.io/mozufu/pirc-gateway@{D1}\nPIRC_NODE_IMAGE=ghcr.io/mozufu/pirc-node@{D2}\nPIRC_UPDATER_IMAGE=ghcr.io/mozufu/pirc-updater@{D3}\n"
        );
        let images = Images::parse(&text).unwrap();
        assert_eq!(images.web, None);
        assert_eq!(images.services().len(), 2);
        images.check_names("ghcr.io/mozufu").unwrap();
        assert!(!images.render("x").contains(WEB_VAR));
    }

    #[test]
    fn refuses_anything_else() {
        let gateway = format!("PIRC_GATEWAY_IMAGE=ghcr.io/mozufu/pirc-gateway@{D1}");
        let node = format!("PIRC_NODE_IMAGE=ghcr.io/mozufu/pirc-node@{D2}");
        let updater = format!("PIRC_UPDATER_IMAGE=ghcr.io/mozufu/pirc-updater@{D3}");
        Images::parse(&format!("{gateway}\n{node}\n{updater}")).unwrap();
        for text in [
            gateway.clone(),
            format!("{gateway}\n{node}"),
            format!("{gateway}\n{gateway}\n{node}\n{updater}"),
            format!("{gateway}\n{node}\n{updater}\nPIRC_WEB_IMAGE="),
            format!("{gateway}\n{node}\n{updater}\nPIRC_WEB_IMAGE=ghcr.io/mozufu/pirc-web:0.11.0"),
            format!("{gateway}\n{node}\n{updater}\nPIRC_TIMEZONE=UTC"),
            format!("{gateway}\n{node}\n{updater}\nCOMPOSE_FILE=other.yaml"),
            format!("{gateway}\nPIRC_NODE_IMAGE=ghcr.io/mozufu/pirc-node:0.11.0"),
            format!("{gateway}\nPIRC_NODE_IMAGE=ghcr.io/mozufu/pirc-node@sha256:<digest>"),
            format!("{gateway}\nPIRC_NODE_IMAGE=\"ghcr.io/mozufu/pirc-node@{D2}\""),
            format!(
                "{gateway}\nPIRC_NODE_IMAGE=ghcr.io/mozufu/pirc-node@{}",
                D2.to_uppercase()
            ),
            format!("{gateway}\nPIRC_NODE_IMAGE=$(id)@{D2}"),
            format!("{gateway}\nexport {node}"),
        ] {
            assert!(Images::parse(&text).is_err(), "accepted: {text}");
        }
    }
}
