//! `pirc-release-info check <index.json> [release.json…]`: the one validator
//! behind `scripts/release-info.ts` (P45). Exit status 0 when everything is
//! valid, 1 with a readable reason on stderr otherwise, 2 for a usage error.

use std::process::ExitCode;

use pirc_release_info::{check_file_matches_entry, parse_index, parse_release_file};

const USAGE: &str = "usage: pirc-release-info check [--allow-unknown] <index.json> [release.json…]";

fn main() -> ExitCode {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().map(String::as_str) != Some("check") {
        eprintln!("{USAGE}");
        return ExitCode::from(2);
    }
    args.remove(0);
    let allow_unknown = args.iter().any(|arg| arg == "--allow-unknown");
    args.retain(|arg| arg != "--allow-unknown");
    if args.is_empty() {
        eprintln!("{USAGE}");
        return ExitCode::from(2);
    }
    match check(&args, allow_unknown) {
        Ok(summary) => {
            println!("{summary}");
            ExitCode::SUCCESS
        }
        Err(reason) => {
            eprintln!("error: {reason}");
            ExitCode::FAILURE
        }
    }
}

fn read(path: &str) -> Result<String, String> {
    std::fs::read_to_string(path).map_err(|error| format!("{path}: {error}"))
}

fn check(paths: &[String], allow_unknown: bool) -> Result<String, String> {
    let index_path = &paths[0];
    let parsed =
        parse_index(&read(index_path)?).map_err(|error| format!("{index_path}: {error}"))?;
    // A reader tolerates what it does not know; the owner's check does not,
    // because here an unknown value is most likely a typo.
    if parsed.needs_newer_version && !allow_unknown {
        return Err(format!(
            "{index_path}: contains a field or value this validator does not know \
             (a typo? pass --allow-unknown if a newer format is intended)"
        ));
    }
    for path in &paths[1..] {
        let file = parse_release_file(&read(path)?).map_err(|error| format!("{path}: {error}"))?;
        let entry = parsed
            .index
            .releases
            .iter()
            .find(|entry| entry.version == file.version)
            .ok_or_else(|| {
                format!(
                    "{path}: version {} is not listed in {index_path}",
                    file.version
                )
            })?;
        check_file_matches_entry(entry, &file).map_err(|reason| {
            format!(
                "{path}: does not match the index entry for {}: {}",
                file.version,
                reason.as_str()
            )
        })?;
    }
    Ok(format!(
        "ok: {index_path} ({} releases, {} advisories){}",
        parsed.index.releases.len(),
        parsed.index.advisories.len(),
        if paths.len() > 1 {
            format!(", {} release file(s)", paths.len() - 1)
        } else {
            String::new()
        },
    ))
}
