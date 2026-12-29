"""Stage and verify notices for the entire Cargo.lock, offline (Python 3.11+)."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import tomllib


# Some published manifests omit authors or list only the maintainers. Use
# the upstream MIT copyright lines at the package's .cargo_vcs_info.json
# revision in preference to those names. Keys are commits, not crate lists:
# all published members of the same workspace share the upstream notice.
COPYRIGHT = {
    # Nugine/simd, LICENSE
    "d74c030d9dc4f3cae02146d1f497ff62726ef09a": "2021 Nugine",
    # jni-rs/jni-rs, LICENSE-MIT
    "5ae9458a4ec44c5318f37ddc7569c1d4ae8a69e7": "2016 Prevoty, Inc. and jni-rs contributors",
    "33045a124105c939d1e2cbdcb5a39e5d868ffa03": "2016 Prevoty, Inc. and jni-rs contributors",
    # jni-rs/jni-sys, LICENSE-MIT
    "64d77b7a5f119d7b55b4e2c169a4668067ff59e6": "2015 The rust-jni-sys Developers",
    # oxc-project/oxc and oxc-project/oxc-browserslist, LICENSE
    "7f56ec9301e7327b4402c3010c87803b58b6ea30": "2024-present VoidZero Inc. & Contributors\nCopyright (c) 2023 Boshen",
    "a9b49a18042671c91811dc1074e01b9c08331327": "2021-present Pig Fang\nCopyright (c) 2024-present Boshen",
    # DelSkayn/rquickjs, LICENSE
    "65683b3eb73a1818287357ddf2c3fddd23d281d4": "2020 Mees Delzenne\nCopyright (c) 2025 Rquickjs Contributors",
    # Spxg/sqlite-wasm-rs, LICENSE
    "3d8318430bacd7d6a1aafdf5b5e54fb0fee8d451": "2024 Spxg",
    # rustls/rustls-platform-verifier, LICENSE-MIT
    "252e25161a91af476cbea620e29d277592d27ec7": "2022 1Password",
}

MIT = """MIT License

Copyright (c) {holder}

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""

LICENSE = re.compile(r"(^|[._-])(licen[cs]e|copying)([._-]|$)", re.I)
NOTICE = re.compile(r"^(notice|copyright|third.?party.?notices)([._-]|$)", re.I)


def identity(package):
    return f"{package['name']}@{package['version']}"


def generated(crate, package):
    # Choose MIT only when offered independently, never for a conjunction.
    terms = package.get("license", "").split(" OR ")
    info = crate / ".cargo_vcs_info.json"
    revision = json.loads(info.read_bytes())["git"]["sha1"] if info.exists() else None
    holder = COPYRIGHT.get(revision) or ", ".join(package.get("authors", [])).strip()
    if "MIT" not in terms or any(" AND " in term for term in terms) or not holder:
        raise ValueError(f"{identity(package)}: no licence text or supported attribution")
    return MIT.format(holder=holder).encode()


def collect(crate, package):
    files = {}
    licences = []
    declared = package.get("license-file")
    for file in sorted(crate.rglob("*")):
        if file.is_symlink():
            raise ValueError(f"Unexpected vendor symlink: {file}")
        if not file.is_file():
            continue
        name = file.relative_to(crate).as_posix()
        # r-efi ships its MIT text and copyright list in AUTHORS.
        authors = name == "AUTHORS" and b"Permission is hereby granted" in file.read_bytes()
        own = authors or name == declared or ("/" not in name and LICENSE.search(name))
        if own or any(LICENSE.search(p) or NOTICE.match(p) for p in Path(name).parts):
            data = file.read_bytes()
            if data.strip():
                files[name] = data
                if own:
                    licences.append(name)
    if declared and declared not in licences:
        raise ValueError(f"{identity(package)}: missing {declared}")
    if not licences:
        files["LICENSE-MIT"] = generated(crate, package)
        licences.append("LICENSE-MIT")
    return files, licences


def stage(vendor, output):
    inventory = {}
    # cargo vendor is flat. Nix's fetchCargoVendor groups packages by
    # registry; never descend into examples within a package.
    for entry in sorted(vendor.iterdir()):
        if entry.is_symlink():
            raise ValueError(f"Unexpected vendor symlink: {entry}")
    manifests = list(vendor.glob("*/Cargo.toml"))
    if not manifests:
        manifests = list(vendor.glob("source-*/*/Cargo.toml"))
    for manifest in sorted(manifests):
        crate = manifest.parent
        if crate.is_symlink() or manifest.is_symlink():
            raise ValueError(f"Unexpected vendor symlink: {manifest}")
        package = tomllib.loads((crate / "Cargo.toml").read_text())["package"]
        key = identity(package)
        if key in inventory:
            raise ValueError(f"Duplicate crate: {key}")
        files, licences = collect(crate, package)
        hashes = {}
        for name, data in files.items():
            dest = output / crate.name / name
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(data)
            hashes[name] = hashlib.sha256(data).hexdigest()
        inventory[key] = dict(directory=crate.name, licences=licences, files=hashes)
    output.mkdir(parents=True, exist_ok=True)
    (output / "index.json").write_text(json.dumps(inventory, indent=2, sort_keys=True) + "\n")


def verify(output, lock):
    packages = tomllib.loads(lock.read_text())["package"]
    locked = [identity(p) for p in packages if "source" in p]
    index = json.loads((output / "index.json").read_bytes())
    if not locked or len(set(locked)) != len(locked) or set(locked) != set(index):
        raise ValueError(f"Notice index differs from Cargo.lock: {sorted(set(locked) ^ set(index))}")
    for key, item in index.items():
        if not item["licences"] or not set(item["licences"]) <= item["files"].keys():
            raise ValueError(f"{key}: no licence in index")
        for name, digest in item["files"].items():
            file = output / item["directory"] / name
            if not file.is_file() or file.is_symlink() or not file.stat().st_size or (
                hashlib.sha256(file.read_bytes()).hexdigest() != digest
            ):
                raise ValueError(f"{key}: missing or changed {name}")
    print(f"Verified notices for {len(locked)} locked crates")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lock", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--vendor", type=Path, help="stage before verifying")
    args = parser.parse_args()
    if args.vendor:
        stage(args.vendor, args.output)
    verify(args.output, args.lock)
