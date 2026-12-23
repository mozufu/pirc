#!/usr/bin/env bash
# The Docker spike of plans/updates.md step 5a: run the node's Linux sandbox
# tests, its start-up probe and Chromium's renderer-sandbox probe in a
# container under each level of settings, and print one table row per check.
#
#   deploy/docker/spike/spike.sh <docker|podman> [level...]
#
# Needs bash 4.4 or later, and the build volume (see README.md). Results also
# go to results/<setup>-<level>.txt beside this script.
set -euo pipefail
cd "$(dirname "$0")"
engine=${1:?docker or podman}
shift
# PIRC_SPIKE_TAG names the host set-up in the table and the result files
# (e.g. docker-restricted, podman-rootless); the engine by default.
tag=${PIRC_SPIKE_TAG:-$engine}
image=localhost/pirc-spike-run:latest
volume=${PIRC_SPIKE_VOLUME:-pirc-spike-target}
profile_url=https://raw.githubusercontent.com/moby/profiles/refs/tags/seccomp/v0.3.0/seccomp/default.json
# What Docker's default refuses without CAP_SYS_ADMIN (and chroot, which it
# allows only with CAP_SYS_CHROOT; Chromium's zygote needs it), all allowed; the
# removal levels below take one away at a time to find what is needed.
CANDIDATE=(chroot clone clone3 fsconfig fsmount fsopen mount mount_setattr move_mount open_tree
  pivot_root setdomainname sethostname setns umount2 unshare)
# What the removal levels measured as needed (plans/docker-spike.md): the
# sandbox's namespaces and file system, and chroot for Chromium's zygote.
read -ra NARROW <<<"${PIRC_SPIKE_NARROW:-chroot clone mount pivot_root umount2 unshare}"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p results
curl -fsSL "$profile_url" -o "$work/default.json"
profile() { # name syscall...: write a profile, print its path
  local name=$1
  shift
  python3 -I ../seccomp.py "$work/default.json" "$work/$name.json" "$@"
  echo "$work/$name.json"
}

case $engine in
  docker)
    unmask=(--security-opt systempaths=unconfined)
    has_apparmor=$(docker info --format '{{.SecurityOptions}}' | grep -c apparmor || true)
    home_owner=uid=10001,gid=10001
    ;;
  podman)
    unmask=(--security-opt unmask=ALL)
    has_apparmor=$(podman info --format '{{.Host.Security.AppArmorEnabled}}' | grep -c true || true)
    # Podman refuses uid= and gid= on a tmpfs; U gives it to the run's user.
    home_owner=U
    ;;
  *) echo "unknown engine $engine" >&2; exit 2 ;;
esac
# shellcheck disable=SC2054 # the commas separate tmpfs mount options
hygiene=(--read-only --cap-drop ALL --security-opt no-new-privileges
  --tmpfs /tmp:rw,exec,mode=1777 --tmpfs "/home/pirc:rw,exec,mode=0700,$home_owner")
# AppArmor for the seccomp candidates, where the engine has it: the profile
# named by PIRC_SPIKE_APPARMOR (loaded on the host beforehand), else
# unconfined, because the engine's default profile refuses every mount.
unconfined=() apparmor=() aa_mode=none
if [ "$has_apparmor" != 0 ]; then
  unconfined=(--security-opt apparmor=unconfined)
  aa_mode=${PIRC_SPIKE_APPARMOR:-unconfined}
  apparmor=(--security-opt "apparmor=$aa_mode")
fi

args=() aa=none
set_flags() { # level: the run's settings into args, its AppArmor mode into aa
  local keep=() call drop
  args=() aa=default
  [ "$has_apparmor" != 0 ] || aa=none
  case $1 in
    default) ;;
    hygiene) args=("${hygiene[@]}") ;;
    seccomp-unconfined) args=(--security-opt seccomp=unconfined) ;;
    apparmor-unconfined) args=("${unconfined[@]}") aa=unconfined ;;
    unmask) args=("${unmask[@]}") ;;
    seccomp+apparmor) args=(--security-opt seccomp=unconfined "${unconfined[@]}") aa=unconfined ;;
    open)
      args=(--security-opt seccomp=unconfined "${unconfined[@]}" "${unmask[@]}")
      [ "$has_apparmor" = 0 ] || aa=unconfined ;;
    candidate | candidate-masked | narrow | narrow-masked | without-*)
      if [[ $1 == narrow* ]]; then keep=("${NARROW[@]}")
      elif [[ $1 == without-* ]]; then
        drop=${1#without-}
        for call in "${CANDIDATE[@]}"; do [ "$call" = "$drop" ] || keep+=("$call"); done
      else keep=("${CANDIDATE[@]}"); fi
      args=("${hygiene[@]}" "${apparmor[@]}" --security-opt "seccomp=$(profile "$1" "${keep[@]}")")
      [[ $1 == *-masked ]] || args+=("${unmask[@]}")
      aa=$aa_mode ;;
    proc) set_flags narrow ;; # proc_access runs its own four containers
    *) echo "unknown level $1" >&2; exit 2 ;;
  esac
}

# What an unmasked /proc opens, as the node's user and as container root,
# under the narrow settings with and without the unmask (access only).
proc_access() {
  local out="results/$tag-proc.txt" level user
  : >"$out"
  for level in narrow-masked narrow; do
    set_flags "$level"
    for user in 10001:10001 0:0; do
      echo "LEVEL $tag $level apparmor=$aa user=$user" >>"$out"
      "$engine" run --rm --user "$user" "${args[@]}" "$image" proc 2>&1 \
        | sed "s/^PROC /PROC $level /" >>"$out" || echo "EXIT $?" >>"$out"
    done
  done
  echo "== $tag: /proc and /sys access (level, uid, path, readable, writable)"
  { grep '^PROC' "$out" || true; } | cut -d' ' -f2- | { column -t 2>/dev/null || cat; }
}

levels=("$@")
if [ ${#levels[@]} = 0 ]; then
  levels=(default hygiene seccomp-unconfined unmask open narrow narrow-masked proc)
  # Only where AppArmor exists do these differ from the levels above.
  [ "$has_apparmor" = 0 ] || levels+=(apparmor-unconfined seccomp+apparmor)
fi
for level in "${levels[@]}"; do set_flags "$level"; done # refuse a mistyped level up front

"$engine" build -q -t "$image" -f run.Containerfile . >/dev/null
# The tests write under the build's tmp directory as uid 10001.
"$engine" run --rm --user 0:0 --entrypoint /bin/sh -v "$volume:/target" "$image" \
  -c 'mkdir -p /target/tmp && chown -R 10001:10001 /target/tmp'

row='%-22s %-20s %-10s %-26s %6s %6s %7s %s\n'
# shellcheck disable=SC2059 # the format is the row
printf "$row" setup level apparmor check passed failed skipped verdict
for level in "${levels[@]}"; do
  if [ "$level" = proc ]; then proc_access; continue; fi
  set_flags "$level"
  out="results/$tag-$level.txt"
  {
    echo "LEVEL $tag $level apparmor=$aa"
    echo "FLAGS ${args[*]}"
    "$engine" run --rm --user 10001:10001 -v "$volume:/target" -e PIRC_SPIKE_LOGS \
      "${args[@]}" "$image" 2>&1 || echo "EXIT $?"
  } >"$out"
  results=0
  while read -r _ check passed failed skipped verdict; do
    results=1
    # shellcheck disable=SC2059
    printf "$row" "$tag" "$level" "$aa" "$check" "$passed" "$failed" "$skipped" "$verdict"
  done < <(grep '^RESULT' "$out" || true)
  if [ "$results" = 0 ]; then
    # shellcheck disable=SC2059
    printf "$row" "$tag" "$level" "$aa" "(container)" - - - "did not run: $(tail -n 1 "$out")"
  fi
done
