//! Updates and rollbacks of a Compose install, against a stand-in for the
//! Docker CLI that keeps containers as `docker compose up` would from the
//! image file in the install directory.

use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use pirc_release_info::{GithubRelease, parse_release_file};
use serde_json::json;

use super::*;
use crate::cross::Alone;
use crate::docker::stand_in;
use crate::images::{gateway_name, node_name, updater_name, web_name};

const REGISTRY: &str = "ghcr.io/mozufu";
const OLD: &str = "0.11.0";
const NEW: &str = "0.11.1";

/// The image `name` of `version`, under a digest of its own.
fn image(name: &str, version: &str) -> ImageRef {
    let kind = match name.rsplit('-').next().unwrap() {
        "gateway" => 'a',
        "node" => 'b',
        "web" => 'c',
        _ => 'd',
    };
    let digits: String = version.chars().filter(char::is_ascii_digit).collect();
    ImageRef::new(name, &format!("sha256:{kind}{digits:0>63}")).unwrap()
}

/// What an install of `version` runs, with or without the `web` service; the
/// updater's image is always that of [`OLD`].
fn release(version: &str, web: bool) -> Images {
    Images {
        gateway: image(&gateway_name(REGISTRY), version),
        node: image(&node_name(REGISTRY), version),
        web: web.then(|| image(&web_name(REGISTRY), version)),
        updater: image(&updater_name(REGISTRY), OLD),
    }
}

#[derive(Default)]
struct Engine {
    dir: PathBuf,
    /// The services `compose.yaml` defines.
    services: Vec<String>,
    /// Images on the host and in the registry: reference to version label.
    local: BTreeMap<String, String>,
    registry: BTreeMap<String, String>,
    /// Service to the image its container was created from.
    containers: BTreeMap<String, String>,
    /// Images whose container keeps restarting.
    broken: BTreeSet<String>,
    /// The services recreated, in order.
    recreated: Vec<String>,
}

impl Engine {
    fn version(&self, reference: &str) -> serde_json::Value {
        json!({ "org.opencontainers.image.version": self.local[reference] })
    }

    fn answer(&mut self, args: &[&str]) -> Result<String, String> {
        let service_of = |label: &str| label.rsplit('=').next().unwrap().to_owned();
        match args {
            ["ps", "--all", "--filter", ..] => Ok("pirc\n".to_owned()),
            ["ps", "--all", "--quiet", "--filter", _, "--filter", label] => {
                let service = service_of(label);
                Ok(if self.containers.contains_key(&service) {
                    format!("{service}\n")
                } else {
                    String::new()
                })
            }
            ["container", "inspect", id] => {
                let reference = &self.containers[*id];
                Ok(json!([{
                    "Config": { "Image": reference, "Labels": self.version(reference) },
                    "Image": format!("id:{reference}"),
                    "State": { "Running": true, "Restarting": false },
                    "RestartCount": u64::from(self.broken.contains(reference)),
                }])
                .to_string())
            }
            ["image", "inspect", reference] => {
                if !self.local.contains_key(*reference) {
                    return Err(format!("no such image {reference}"));
                }
                Ok(json!([{
                    "Id": format!("id:{reference}"),
                    "Config": { "Labels": self.version(reference) },
                }])
                .to_string())
            }
            ["pull", "--quiet", reference] => {
                let version = self.registry.get(*reference).ok_or("not in the registry")?;
                self.local.insert((*reference).to_owned(), version.clone());
                Ok(String::new())
            }
            [
                "compose",
                "--project-name",
                "pirc",
                "--env-file",
                FILE,
                rest @ ..,
            ] => match rest {
                ["config", "--services"] => Ok(self.services.join("\n")),
                ["up", "--detach", "--no-deps", "--pull", "never", service] => {
                    let text = fs::read_to_string(self.dir.join(FILE)).unwrap();
                    let images = Images::parse(&text)?;
                    let reference = images
                        .services()
                        .into_iter()
                        .find(|(name, _)| name == service)
                        .ok_or_else(|| format!("no image for {service}"))?
                        .1
                        .to_string();
                    assert!(
                        self.local.contains_key(&reference),
                        "{reference} not pulled"
                    );
                    self.containers.insert((*service).to_owned(), reference);
                    self.recreated.push((*service).to_owned());
                    Ok(String::new())
                }
                ["stop", ..] => Ok(String::new()),
                _ => panic!("docker compose {rest:?}"),
            },
            _ => panic!("docker {args:?}"),
        }
    }
}

/// An install directory running `installed`, with [`NEW`] in the registry.
struct Fixture {
    tmp: tempfile::TempDir,
    engine: Rc<RefCell<Engine>>,
    journal: Journal,
}

impl Fixture {
    fn new(installed: &Images) -> Self {
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join("install");
        fs::create_dir(&dir).unwrap();
        fs::write(dir.join(FILE), installed.render("test")).unwrap();
        let mut engine = Engine {
            dir,
            services: ["net", "gateway", "chat", "updater"]
                .map(str::to_owned)
                .to_vec(),
            ..Engine::default()
        };
        if installed.web.is_some() {
            engine.services.push(WEB.to_owned());
        }
        for (service, image) in installed.services() {
            engine
                .containers
                .insert(service.to_owned(), image.to_string());
        }
        for version in [OLD, NEW] {
            for (_, image) in release(version, true).services() {
                engine
                    .registry
                    .insert(image.to_string(), version.to_owned());
            }
        }
        for (_, image) in installed.services() {
            let version = engine.registry[&image.to_string()].clone();
            engine.local.insert(image.to_string(), version);
        }
        let engine = Rc::new(RefCell::new(engine));
        let shared = Rc::clone(&engine);
        stand_in::set(move |args| shared.borrow_mut().answer(args));
        let journal = Journal::open(&tmp.path().join("state")).unwrap();
        Self {
            tmp,
            engine,
            journal,
        }
    }

    fn open(&self) -> Result<Install, String> {
        Install::open_in(self.tmp.path().join("install"))
    }

    fn file(&self, name: &str) -> Option<Images> {
        let text = fs::read_to_string(self.tmp.path().join("install").join(name)).ok()?;
        Some(Images::parse(&text).unwrap())
    }

    /// The containers run exactly `images`.
    fn runs(&self, images: &Images) {
        let expected: BTreeMap<String, String> = images
            .services()
            .into_iter()
            .map(|(service, image)| (service.to_owned(), image.to_string()))
            .collect();
        assert_eq!(self.engine.borrow().containers, expected);
    }

    fn recreated(&self) -> Vec<String> {
        std::mem::take(&mut self.engine.borrow_mut().recreated)
    }

    /// A plan from the installed images to `next`, recorded and pulled, as
    /// `compose update` records it.
    fn prepare(&self, install: &Install, next: &Images, consent: Consent) -> Entry {
        let current = install.read(FILE).unwrap();
        let plan = Plan {
            format: PLAN_FORMAT,
            id: new_id().unwrap(),
            action: Action::Update,
            consent,
            install: compose_install(install),
            from_version: OLD.to_owned(),
            to_version: NEW.to_owned(),
            release: None,
            changes: changes(&current, next),
            created_at: now().to_rfc3339(),
        };
        let mut entry = self
            .journal
            .begin(plan, kept(install), None, false)
            .unwrap();
        pull(next, NEW, None).unwrap();
        entry.record(State::Ready, "").unwrap();
        entry
    }

    fn update(&self, install: &Install, next: &Images) -> (Entry, Result<(), String>) {
        let current = install.read(FILE).unwrap();
        let mut entry = self.prepare(install, next, Consent::OwnerCli);
        let done = apply(install, &mut entry, &current, next, Duration::ZERO, false);
        (entry, done)
    }

    fn roll_back(&self, install: &Install) -> Result<(), String> {
        let current = install.read(FILE)?;
        let options = Options {
            allow_prereleases: false,
            inside_waiting_period: false,
            settle: Duration::ZERO,
            backup: false,
            registry: REGISTRY.to_owned(),
        };
        return_to_previous(install, &current, &self.journal, &options)
    }
}

/// The target the updater takes from a release of [`NEW`] that lists all four
/// images.
fn chosen(installed: &Images) -> Images {
    let listed: Vec<String> = [
        gateway_name(REGISTRY),
        node_name(REGISTRY),
        web_name(REGISTRY),
        updater_name(REGISTRY),
    ]
    .iter()
    .map(|name| {
        let image = image(name, NEW);
        format!(r#"{{"name":"{name}","digest":"{}"}}"#, image.digest)
    })
    .collect();
    let published = "2026-12-01T00:00:00Z";
    let index = parse_index(&format!(
        r#"{{"format":1,"updatedAt":"{published}","releases":[{{"version":"{NEW}","tag":"v{NEW}","publishedAt":"{published}","status":"supported","prerelease":false,"summary":{{"en":"x"}}}}],"advisories":[]}}"#
    ))
    .unwrap()
    .index;
    let file = parse_release_file(&format!(
        r#"{{"format":1,"version":"{NEW}","tag":"v{NEW}","commit":"0123456789abcdef0123456789abcdef01234567","url":"https://github.com/mozufu/pirc/releases/tag/v{NEW}","apiVersion":2,"nodeProtocol":17,"schema":{{"gateway":{{"target":1,"from":[1]}},"node":{{"target":1,"from":[1]}}}},"rewrites":[],"chromiumMinimum":"131.0.6778.0","assets":[],"images":[{}]}}"#,
        listed.join(",")
    ))
    .unwrap();
    let github = GithubRelease {
        immutable: true,
        prerelease: false,
        published_at: Timestamp::parse(published).unwrap(),
    };
    let target = target::choose(
        &index,
        Some(ReleaseFacts {
            tag: format!("v{NEW}"),
            file,
            github,
        }),
        &Request {
            installed: &Version::parse(OLD).unwrap(),
            wanted: &Version::parse(NEW).unwrap(),
            allow_prereleases: false,
            inside_waiting_period: false,
            now: Timestamp::parse("2026-12-10T00:00:00Z").unwrap(),
            registry: REGISTRY,
        },
        installed.web.is_some(),
    )
    .unwrap();
    Images {
        gateway: target.gateway,
        node: target.node,
        web: target.web,
        updater: installed.updater.clone(),
    }
}

#[test]
fn a_four_image_install_is_updated_and_rolled_back() {
    let (old, new) = (release(OLD, true), release(NEW, true));
    let fixture = Fixture::new(&old);
    let install = fixture.open().unwrap();
    assert_eq!(install.installed(&old).unwrap().to_string(), OLD);

    let next = chosen(&old);
    assert_eq!(next, new);
    let (entry, done) = fixture.update(&install, &next);
    done.unwrap();
    assert_eq!(entry.state, State::Done);
    let components: Vec<_> = entry
        .plan
        .changes
        .iter()
        .map(|change| change.component.as_str())
        .collect();
    assert_eq!(components, ["gateway", "chat", "web"]);
    assert_eq!(fixture.recreated(), ["gateway", "chat", "web"]);
    fixture.runs(&new);
    assert_eq!(fixture.file(FILE), Some(new.clone()));
    assert_eq!(fixture.file(PREVIOUS), Some(old.clone()));
    assert_eq!(install.installed(&new).unwrap().to_string(), NEW);

    fixture.roll_back(&install).unwrap();
    assert_eq!(fixture.recreated(), ["gateway", "chat", "web"]);
    fixture.runs(&old);
    assert_eq!(fixture.file(FILE), Some(old));
    assert_eq!(fixture.file(PREVIOUS), Some(new));
}

#[test]
fn a_web_service_that_does_not_stay_up_returns_every_service() {
    let (old, new) = (release(OLD, true), release(NEW, true));
    let fixture = Fixture::new(&old);
    let install = fixture.open().unwrap();
    fixture
        .engine
        .borrow_mut()
        .broken
        .insert(new.web.as_ref().unwrap().to_string());
    let (entry, done) = fixture.update(&install, &new);
    let problem = done.unwrap_err();
    assert!(problem.starts_with("web restarted"), "{problem}");
    assert_eq!(entry.state, State::RolledBack);
    fixture.runs(&old);
    assert_eq!(fixture.file(FILE), Some(old));
    assert_eq!(fixture.file(PREVIOUS), None);
}

#[test]
fn an_interrupted_update_is_rolled_back_with_the_web_image() {
    let (old, new) = (release(OLD, true), release(NEW, true));
    let fixture = Fixture::new(&old);
    let install = fixture.open().unwrap();
    let mut entry = fixture.prepare(&install, &new, Consent::OwnerCli);
    // Stopped after the swap, with only the Gateway recreated.
    entry.record(State::Swapping, "").unwrap();
    install.swap_files(&new, Some(&old), "test").unwrap();
    entry.record(State::Restarting, "").unwrap();
    docker::up("pirc", "gateway").unwrap();
    drop(entry);

    let entry = fixture.journal.active().unwrap().unwrap();
    let current = install.read(FILE).unwrap();
    reconcile(&install, entry, &current, Duration::ZERO, true).unwrap();
    fixture.runs(&old);
    assert_eq!(fixture.file(FILE), Some(old));
    assert_eq!(fixture.file(PREVIOUS), None);
    assert_eq!(
        fixture.journal.last().unwrap().unwrap().state,
        State::RolledBack
    );
}

#[test]
fn an_install_without_the_web_service_is_updated_without_it() {
    let (old, new) = (release(OLD, false), release(NEW, false));
    let fixture = Fixture::new(&old);
    let install = fixture.open().unwrap();
    // The release lists a Web image; this install has no service for it.
    let next = chosen(&old);
    assert_eq!(next, new);
    fixture.update(&install, &next).1.unwrap();
    assert_eq!(fixture.recreated(), ["gateway", "chat"]);
    fixture.runs(&new);
    fixture.roll_back(&install).unwrap();
    fixture.runs(&old);
    assert_eq!(fixture.file(FILE), Some(old));
}

#[test]
fn a_plan_prepared_before_the_web_service_was_added_changes_nothing() {
    let (old, new) = (release(OLD, false), release(NEW, false));
    let fixture = Fixture::new(&old);
    let install = fixture.open().unwrap();
    let mut entry = fixture.prepare(&install, &new, Consent::BoundGrant);
    entry.record(State::Consented, "").unwrap();
    entry.record(State::Draining, "").unwrap();
    entry.record(State::BackingUp, "").unwrap();
    // The owner adds the service before the drained plan is applied.
    let with_web = release(OLD, true);
    install.swap_files(&with_web, None, "test").unwrap();
    let problem = apply_granted(&install, &mut entry, Duration::ZERO, &Alone).unwrap_err();
    assert!(
        problem.contains("changed after the plan was prepared"),
        "{problem}"
    );
    assert_eq!(entry.state, State::Aborted);
    assert_eq!(fixture.file(FILE), Some(with_web));
    assert!(fixture.recreated().is_empty());
}

#[test]
fn a_rollback_needs_a_web_image_where_the_install_runs_web() {
    let (old, new) = (release(OLD, false), release(NEW, true));
    let fixture = Fixture::new(&new);
    let install = fixture.open().unwrap();
    // The previous file is from before the web service was added.
    install.swap_files(&new, Some(&old), "test").unwrap();
    let problem = fixture.roll_back(&install).unwrap_err();
    assert!(
        problem.contains("has no PIRC_WEB_IMAGE") && problem.contains("Nothing was changed"),
        "{problem}"
    );
    fixture.runs(&new);
    assert_eq!(fixture.file(FILE), Some(new));
    assert!(fixture.journal.last().unwrap().is_none());

    // The other way round, the line of a removed service is dropped.
    let back = rollback_target(&release(NEW, false), release(OLD, true)).unwrap();
    assert_eq!(back, release(OLD, false));
}

#[test]
fn the_image_file_and_compose_yaml_must_agree_on_web() {
    let fixture = Fixture::new(&release(OLD, true));
    fixture
        .engine
        .borrow_mut()
        .services
        .retain(|name| name != WEB);
    let problem = fixture.open().map(drop).unwrap_err();
    assert!(problem.contains("has no web service"), "{problem}");

    // A release's Web image written into compose.yaml by hand.
    let fixture = Fixture::new(&release(OLD, false));
    let web = image(&web_name(REGISTRY), OLD).to_string();
    {
        let mut engine = fixture.engine.borrow_mut();
        engine.services.push(WEB.to_owned());
        engine.containers.insert(WEB.to_owned(), web.clone());
        engine.local.insert(web, OLD.to_owned());
    }
    let problem = fixture.open().map(drop).unwrap_err();
    assert!(problem.contains("does not name"), "{problem}");

    // A `web` service of the owner's own is none of the updater's business.
    let own = "docker.io/library/caddy:2".to_owned();
    {
        let mut engine = fixture.engine.borrow_mut();
        engine.containers.insert(WEB.to_owned(), own.clone());
        engine.local.insert(own, "2".to_owned());
    }
    fixture.open().unwrap();
}

#[test]
fn a_web_image_of_another_release_is_not_one_install() {
    let mut mixed = release(OLD, true);
    mixed.web = release(NEW, true).web;
    let fixture = Fixture::new(&mixed);
    let install = fixture.open().unwrap();
    let problem = install.installed(&mixed).unwrap_err();
    assert_eq!(
        problem,
        format!("gateway runs {OLD} and web runs {NEW}: one version per install")
    );
}
