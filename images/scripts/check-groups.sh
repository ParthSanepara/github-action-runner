#!/bin/bash
# check-groups.sh: checks images/groups.json against the scripts and the
# Dockerfile (run in CI lint). A group only gets the toolset keys and files
# it lists, so a script reading anything else would see null or nothing:
#   - every build script is in exactly one group;
#   - every toolset key a script names (.key or .pins.name) is in its group;
#   - every images/ file a script reads (locks/...) is in its group's files;
#   - the Dockerfile mounts every group.
set -euo pipefail
cd "$(dirname "$0")/../.."
manifest=images/groups.json
toolset=images/toolset.json
fail=0
err() { echo "::error::$*"; fail=1; }

top_keys=$(jq -r 'keys[] | select(. != "pins" and (startswith("_") | not))' "${toolset}")
for path in images/scripts/build/*.sh; do
    script=$(basename "${path}" .sh)
    groups=$(jq -r --arg s "${script}" 'to_entries[] | select(.value | type == "object" and (.scripts | index($s))) | .key' "${manifest}")
    count=$(grep -c . <<<"${groups}" || true)
    if [[ "${count}" != 1 ]]; then err "${script}.sh is in ${count} groups (must be in exactly one)"; continue; fi
    group=${groups}
    keys=$(jq -r --arg g "${group}" '.[$g].keys[]' "${manifest}")
    files=$(jq -r --arg g "${group}" '.[$g].files[]' "${manifest}")

    used=$(grep -oE '\.pins\.[a-z_]+' "${path}" | sed 's/^\.//' || true)
    for key in ${top_keys}; do
        grep -qE "\.${key}([^a-zA-Z0-9_]|$)" "${path}" && used+=$'\n'"${key}"
    done
    while read -r key; do
        [[ -z "${key}" ]] || grep -qx "${key}" <<<"${keys}" \
            || err "${script}.sh (group ${group}) reads .${key}, not in groups.json ${group}.keys"
    done < <(sort -u <<<"${used}")
    while read -r file; do
        [[ -n "${file}" ]] || continue
        covered=0
        for f in ${files}; do [[ "${file}" == "${f}" || "${file}" == "${f}/"* ]] && covered=1; done
        [[ "${covered}" == 1 ]] || err "${script}.sh (group ${group}) reads images/${file}, not in groups.json ${group}.files"
    done < <(grep -oE 'IMAGE_FOLDER[^}]*\}/[A-Za-z0-9_./-]+' "${path}" | sed 's|^[^}]*}/||' | grep -v '^scripts/' | sort -u)
done
for group in $(jq -r 'keys[] | select(startswith("_") | not)' "${manifest}"); do
    grep -q "source=/groups/${group}," Dockerfile || err "Dockerfile has no RUN mounting /groups/${group}"
done
[[ "${fail}" == 0 ]] && echo "groups.json OK"
exit "${fail}"
