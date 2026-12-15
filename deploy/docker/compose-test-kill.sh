#!/usr/bin/env bash
# The host dies, for compose-test.sh's update scenarios: the main process of
# every container of the Compose project and of the test's helpers is killed
# (SIGKILL, no shutdown), and the Docker daemon is restarted as a reboot would.
# The containers come back by their restart policies. Returns once the daemon
# answers again.
#
#   compose-test-kill.sh
#
# Not `docker kill`: Docker counts that as a stop by hand and then leaves a
# container with `restart: unless-stopped` stopped, which a crash or a reboot
# never does. Needs PIRC_STACK_PROJECT and PIRC_STACK_HELPERS (the helpers'
# container names) and sudo, so only a CI runner or a machine that may restart
# Docker runs it.
#
# A container that Docker does not bring back by its restart policy within
# 30 s of the daemon (a race between the kill and the daemon's stop; the
# updater has been seen left exited) is reported with its state and started
# by hand: the scenarios test what the updater does after a crash, not
# Docker's restart policy.
set -uo pipefail
# shellcheck disable=SC2046
ids=$(
  docker ps -q --no-trunc --filter "label=com.docker.compose.project=${PIRC_STACK_PROJECT}"
  docker inspect --format '{{.Id}}' ${PIRC_STACK_HELPERS:-} 2> /dev/null || true
)
# shellcheck disable=SC2086
pids=$(docker inspect --format '{{.State.Pid}}' $ids 2> /dev/null | grep -v '^0$' || true)
# shellcheck disable=SC2086
if [ -n "$pids" ]; then sudo kill -9 $pids || true; fi
sudo systemctl restart docker
for _ in $(seq 1 120); do
  docker info > /dev/null 2>&1 && break
  sleep 1
done
if ! docker info > /dev/null 2>&1; then
  echo "Docker did not come back" >&2
  exit 1
fi
for _ in $(seq 1 30); do
  down=""
  for id in $ids; do
    [ "$(docker inspect --format '{{.State.Running}}' "$id" 2> /dev/null)" = false ] && down="$down $id"
  done
  [ -z "$down" ] && exit 0
  sleep 1
done
for id in $down; do
  docker inspect --format 'compose-test-kill: {{.Name}} was not restarted by Docker: {{.State.Status}}, exit code {{.State.ExitCode}}, finished {{.State.FinishedAt}}, restarts {{.RestartCount}}, policy {{.HostConfig.RestartPolicy.Name}}' "$id" >&2
  docker start "$id" > /dev/null
done
