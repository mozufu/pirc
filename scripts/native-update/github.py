"""GitHub's release information and downloads as files, for the native update test.

  github.py <dir> <platform> <archives dir> <from> <to> <broken> <again>

Writes the release index (every version supported, published three days ago)
and, for each version after <from>, the Releases API answer, the
pirc-release.json whose digest it gives and the release's archive, under the
paths the updater and the Gateway read from a GitHub stand-in
(PIRC_UPDATES_GITHUB_BASE, crates/pirc-release-fetch). Serve <dir> with
`python3 -m http.server --bind 127.0.0.1 --directory <dir> <port>`.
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
    root, platform, archives, first, *later = sys.argv[1:]
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    published = stamp(now - datetime.timedelta(days=3))
    versions = [first, *later]
    entries = [
        {
            "version": version,
            "tag": "v" + version,
            "publishedAt": published,
            "status": "supported",
            "prerelease": False,
            "summary": {"en": "Test release " + version},
        }
        for version in versions
    ]
    index = {"format": 1, "updatedAt": stamp(now), "releases": entries, "advisories": []}
    put(root, "raw/mozufu/pirc/main/release/index.json", json.dumps(index).encode())
    for version in later:
        tag = "v" + version
        name = "pirc-v%s-%s.tar.gz" % (version, platform)
        source = os.path.join(archives, name)
        with open(source, "rb") as file:
            data = file.read()
        put(root, "mozufu/pirc/releases/download/%s/%s" % (tag, name), data)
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
            "assets": [
                {
                    "name": name,
                    "platform": platform,
                    "sha256": hashlib.sha256(data).hexdigest(),
                    "size": len(data),
                }
            ],
            "images": [],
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
