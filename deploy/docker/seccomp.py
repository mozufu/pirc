"""Write a seccomp profile: Docker's default profile, pinned, plus an allow
rule for the given system calls (the ones bubblewrap is measured to need).

    python3 -I seccomp.py <default.json> <out.json> <syscall>...

Docker's default allows namespace and mount calls only to a process with
CAP_SYS_ADMIN; bubblewrap makes its namespaces without that capability, as
an unprivileged user, so it needs them allowed without it.
"""
import json
import sys

DEFAULT_SHA256 = "6416b47770785a41ac59073cdc77d9fe98517df2799dc83ef207e622de3053f6"


def main() -> None:
    import hashlib

    source, out, *names = sys.argv[1:]
    data = open(source, "rb").read()
    if hashlib.sha256(data).hexdigest() != DEFAULT_SHA256:
        sys.exit(f"{source} is not the pinned default profile")
    profile = json.loads(data)
    if names:
        # A refusing rule for the same call (the default answers clone3 with
        # ENOSYS) would win over the allow, so the calls leave those rules.
        kept = []
        for rule in profile["syscalls"]:
            if rule["action"] != "SCMP_ACT_ALLOW":
                rule["names"] = [name for name in rule["names"] if name not in names]
                if not rule["names"]:
                    continue
            kept.append(rule)
        profile["syscalls"] = kept + [{"names": sorted(names), "action": "SCMP_ACT_ALLOW"}]
    with open(out, "w") as file:
        json.dump(profile, file, indent=1)


main()
