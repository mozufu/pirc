"""GitHub's release information as files, for compose-test.sh's updater checks.

  updater-test-github.py <dir> <gateway 1.0.1> <node 1.0.1> <web 1.0.1>
                         <gateway 1.0.2> <node 1.0.2> <web 1.0.2> [<updater 1.0.1>]

Writes the release index (1.0.0, 1.0.1 and 1.0.2 supported, 1.0.3 withdrawn,
all published three days ago), and for 1.0.1 and 1.0.2 the Releases API answer
and the pirc-release.json whose digest it gives, under the paths the updater
reads from a GitHub stand-in (crates/pirc-release-fetch). Each image argument
is <name>@sha256:<digest>. With an updater image, 1.0.1 lists it too: the updater
installs it after an update to 1.0.1 is done.
"""

import datetime
import hashlib
import json
import os
import sys


def put(root, path, data):
    target = os.path.join(root, path)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, "wb") as file:
        file.write(data)


def stamp(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def main():
    root, g101, n101, w101, g102, n102, w102 = sys.argv[1:8]
    u101 = sys.argv[8:9]
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    published = stamp(now - datetime.timedelta(days=3))
    entries = [
        {
            "version": version,
            "tag": "v" + version,
            "publishedAt": published,
            "status": status,
            "prerelease": False,
            "summary": {"en": "Test release " + version},
        }
        for version, status in [
            ("1.0.0", "supported"),
            ("1.0.1", "supported"),
            ("1.0.2", "supported"),
            ("1.0.3", "withdrawn"),
        ]
    ]
    index = {"format": 1, "updatedAt": stamp(now), "releases": entries, "advisories": []}
    put(root, "raw/mozufu/pirc/main/release/index.json", json.dumps(index).encode())
    for version, images in [
        ("1.0.1", (g101, n101, w101, *u101)),
        ("1.0.2", (g102, n102, w102)),
    ]:
        tag = "v" + version
        release = {
            "format": 1,
            "version": version,
            "tag": tag,
            "commit": "0" * 40,
            "url": "https://github.com/mozufu/pirc/releases/tag/" + tag,
            "apiVersion": 2,
            "nodeProtocol": 1,
            "schema": {
                "gateway": {"target": 1, "from": [1]},
                "node": {"target": 1, "from": [1]},
            },
            "rewrites": [],
            "chromiumMinimum": "131.0.6778.0",
            "assets": [],
            "images": [
                {"name": ref.split("@")[0], "digest": ref.split("@")[1]} for ref in images
            ],
        }
        file = json.dumps(release).encode()
        put(root, "mozufu/pirc/releases/download/%s/pirc-release.json" % tag, file)
        answer = {
            "tag_name": tag,
            "draft": False,
            "prerelease": False,
            "immutable": True,
            "published_at": published,
            "assets": [
                {
                    "name": "pirc-release.json",
                    "digest": "sha256:" + hashlib.sha256(file).hexdigest(),
                }
            ],
        }
        put(root, "api/repos/mozufu/pirc/releases/tags/" + tag, json.dumps(answer).encode())


main()
