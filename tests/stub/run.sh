#!/bin/bash
# Stand-in for actions/runner's run.sh. With FAKE_JOB=<seconds>, runs a
# process named Runner.Worker for that long (a "job"), then exits like an
# ephemeral runner. Otherwise idles until it gets SIGINT.
echo "[stub run.sh] uid=$(id -u)"
if [[ -n "${FAKE_JOB:-}" ]]; then
    cp /bin/sleep /tmp/Runner.Worker
    /tmp/Runner.Worker "${FAKE_JOB}"
    echo "[stub run.sh] job done"
    exit 0
fi
trap 'echo "[stub run.sh] got INT"; exit 0' INT
sleep infinity &
wait
