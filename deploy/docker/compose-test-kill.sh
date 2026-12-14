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
set -uo pipefail
# shellcheck disable=SC2046,SC2086
pids=$(docker inspect --format '{{.State.Pid}}' \
  $(docker ps -q --filter "label=com.docker.compose.project=${PIRC_STACK_PROJECT}") \
  ${PIRC_STACK_HELPERS:-} 2> /dev/null | grep -v '^0$' || true)
# shellcheck disable=SC2086
if [ -n "$pids" ]; then sudo kill -9 $pids || true; fi
sudo systemctl restart docker
for _ in $(seq 1 120); do
  docker info > /dev/null 2>&1 && exit 0
  sleep 1
done
echo "Docker did not come back" >&2
exit 1
