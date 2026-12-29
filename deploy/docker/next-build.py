"""The source of a second build, for compose-test.sh's update between two builds.

  next-build.py <repository root> <destination>

Copies what deploy/docker/Containerfile builds from (the Rust workspace, the
license, the notices, the cargo settings and the Containerfile) into <destination> and makes
a build that differs from this one where an update has to cope with it:

- the product version of every workspace crate is another one (Cargo.toml and
  Cargo.lock), so `--version`, the image labels and `GET /api/updates` name it;
- the node protocol is one higher, so a Gateway of one build refuses a node of
  the other;
- the Gateway's schema has one more step (crates/pirc-gateway/src/updates/
  compose_test.sql). It adds a table and fails, as a migration that cannot
  finish, on a database that holds a workspace named MIGRATION-FAILS
  that was not removed.

Then build the images from <destination> with the same Containerfile:

  docker build -f <destination>/deploy/docker/Containerfile --target gateway <destination>
"""

import os
import re
import shutil
import subprocess
import sys

KEPT = ["crates", ".cargo", "Cargo.toml", "Cargo.lock", "LICENSE", "deploy/docker/Containerfile",
        "deploy/docker/Containerfile.dockerignore", "scripts/crate-notices.py",
        "apps/app/assets/PORTED-NOTICES.txt"]

MIGRATION = """\
-- A step of the build that compose-test.sh updates to (deploy/docker/next-build.py).
CREATE TABLE compose_update_marker (id INTEGER PRIMARY KEY, note TEXT NOT NULL);
INSERT INTO compose_update_marker (id, note) VALUES (1, 'migrated');
-- The same key again, which fails the step, when the database holds a
-- workspace with this name that was not removed.
INSERT INTO compose_update_marker (id, note)
  SELECT 1, 'this migration fails' FROM workspaces
  WHERE display_name = 'MIGRATION-FAILS'
    AND id NOT IN (SELECT workspace_id FROM workspace_removals WHERE status = 'removed');
"""


def read(path):
    with open(path, encoding="utf-8") as file:
        return file.read()


def write(path, text):
    with open(path, "w", encoding="utf-8") as file:
        file.write(text)


def replaced(text, old, new, count=1):
    found = text.count(old)
    if found != count:
        sys.exit("next-build.py: expected %d of %r, found %d" % (count, old, found))
    return text.replace(old, new)


def main():
    root, dest = sys.argv[1:3]
    files = subprocess.run(
        ["git", "-C", root, "ls-files", "-z", "--", *KEPT],
        check=True, stdout=subprocess.PIPE,
    ).stdout.decode().split("\0")
    for name in filter(None, files):
        target = os.path.join(dest, name)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        shutil.copy2(os.path.join(root, name), target)

    manifest = read(os.path.join(dest, "Cargo.toml"))
    found = re.search(r'^version = "(.*)"$', manifest, re.M)
    old = found.group(1)
    head, _, last = old.rpartition(".")
    new = "%s.%d" % (head, int(last) + 1000) if last.isdigit() else old + ".next"
    write(os.path.join(dest, "Cargo.toml"), replaced(manifest, 'version = "%s"' % old, 'version = "%s"' % new))
    lock = read(os.path.join(dest, "Cargo.lock"))
    lock, count = re.subn(r'(name = "pirc-[a-z-]+"\nversion = )"%s"' % re.escape(old), r'\1"%s"' % new, lock)
    if count < 10:
        sys.exit("next-build.py: only %d workspace crates in Cargo.lock" % count)
    write(os.path.join(dest, "Cargo.lock"), lock)

    protocol = os.path.join(dest, "crates/pirc-protocol/src/lib.rs")
    text = read(protocol)
    found = re.search(r"pub const NODE_PROTOCOL_VERSION: u32 = (\d+);", text)
    text = replaced(
        text, found.group(0),
        "pub const NODE_PROTOCOL_VERSION: u32 = %d;" % (int(found.group(1)) + 1),
    )
    write(protocol, text)

    schema = os.path.join(dest, "crates/pirc-gateway/src/db/schema.rs")
    text = read(schema)
    found = re.search(r"pub const SCHEMA_VERSION: i64 = (\d+);", text)
    current = int(found.group(1))
    text = replaced(text, found.group(0), "pub const SCHEMA_VERSION: i64 = %d;" % (current + 1))
    # The anchors are the shape of the schema, not the name of its newest step,
    # so a schema step added later does not break them: the constant goes right
    # before the concatenated `SCHEMA` (after every step's constant), the new
    # entry closes the `fresh` list and the new step closes `steps`.
    text = replaced(
        text,
        "pub(super) const SCHEMA: &str = concat!(\n",
        'pub(super) const COMPOSE_TEST: &str = include_str!("../updates/compose_test.sql");\n'
        "pub(super) const SCHEMA: &str = concat!(\n",
    )
    text = replaced(text, "\n    ],\n    steps: &[", "\n        COMPOSE_TEST,\n    ],\n    steps: &[")
    text = replaced(
        text,
        "\n    ],\n};",
        "\n        Step {\n            from: %d,\n            sql: COMPOSE_TEST,\n        },\n    ],\n};" % current,
    )
    write(schema, text)
    write(os.path.join(dest, "crates/pirc-gateway/src/updates/compose_test.sql"), MIGRATION)
    print("next build: version %s -> %s, node protocol +1, Gateway schema %d -> %d" % (old, new, current, current + 1))


main()
