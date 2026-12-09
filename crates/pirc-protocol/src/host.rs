//! What a pirc binary knows about itself for update checks (M10 step 1):
//! its product version, the platform it was built for and how it was
//! installed. The Gateway reports its own; a node sends its in
//! [`crate::HostReport`] when it registers.

/// The product version, one SemVer for every part.
pub const PRODUCT_VERSION: &str = env!("CARGO_PKG_VERSION");

/// What a node tells the Gateway about the Chromium it would start (P53).
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChromiumReport {
    /// The minimum this node's release carries (four numbers).
    pub minimum: String,
    /// The version the host Chromium reported, when it was read.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub version: Option<String>,
    pub status: ChromiumStatus,
}

/// Whether the host Chromium meets the minimum.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ChromiumStatus {
    /// Its version is the minimum or newer.
    Ok,
    /// Older than the minimum: the browser tools and page reads fail.
    TooOld,
    /// Its version could not be read: treated as too old.
    Unknown,
    /// No Chromium was found, or the browser is turned off.
    Unavailable,
}

/// How this binary was installed, fixed when it is built
/// (`PIRC_INSTALL_KIND` at compile time): `archive` for the release
/// archives, `nix` for the Nix package, `docker` for the images, and
/// `source` for any other build.
pub fn install_kind() -> &'static str {
    match option_env!("PIRC_INSTALL_KIND") {
        Some("archive") => "archive",
        Some("nix") => "nix",
        Some("docker") => "docker",
        _ => "source",
    }
}

/// The platform in the names release assets use (`pirc-release.json`
/// `platform`): `<os>-<arch>`, for example `macos-arm64` or `linux-x86_64`.
pub fn platform() -> String {
    // Rust already names the systems as the assets do (`macos`, `linux`).
    let os = std::env::consts::OS;
    let arch = match std::env::consts::ARCH {
        "aarch64" => "arm64",
        other => other,
    };
    format!("{os}-{arch}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_install_kind_is_a_known_name() {
        assert!(["archive", "nix", "docker", "source"].contains(&install_kind()));
    }

    #[test]
    fn the_platform_uses_release_asset_names() {
        let platform = platform();
        assert!(!platform.contains("aarch64") && !platform.contains("darwin"));
        assert_eq!(platform.matches('-').count(), 1, "{platform}");
    }
}
