#!/bin/bash
# Stand-in for actions/runner's run.sh. With FAKE_JOB=<seconds>, runs a
# process named Runner.Worker for that long (a "job"), then exits like an
# ephemeral runner. Like the real runner, it calls the job-started and
# job-completed hooks around the job, and runs FAKE_JOB_SCRIPT (if set) as
# the job's work. Without FAKE_JOB it idles until it gets SIGINT.
echo "[stub run.sh] uid=$(id -u)"
if [[ -n "${FAKE_JOB:-}" ]]; then
    [[ -n "${ACTIONS_RUNNER_HOOK_JOB_STARTED:-}" ]] && bash "${ACTIONS_RUNNER_HOOK_JOB_STARTED}"
    [[ -n "${FAKE_JOB_SCRIPT:-}" ]] && bash -c "${FAKE_JOB_SCRIPT}"
    cp /bin/sleep /tmp/Runner.Worker
    /tmp/Runner.Worker "${FAKE_JOB}"
    [[ -n "${ACTIONS_RUNNER_HOOK_JOB_COMPLETED:-}" ]] && bash "${ACTIONS_RUNNER_HOOK_JOB_COMPLETED}"
    echo "[stub run.sh] job done"
    exit 0
fi
trap 'echo "[stub run.sh] got INT"; exit 0' INT
sleep infinity &
wait
