#!/bin/bash
# make-groups.sh <images dir> <output dir>: builds one directory per layer
# group from images/groups.json, for the Dockerfile's `groups` stage:
#
#   <output>/<group>/toolset.json            only the group's keys
#   <output>/<group>/scripts/helpers/        all helpers
#   <output>/<group>/scripts/build/<s>.sh    the group's scripts
#   <output>/<group>/scripts.txt             the scripts, in run order
#   <output>/<group>/<file>                  the group's extra files (locks)
#
# Each group's RUN mounts only its directory. BuildKit keys a mount by the
# content of the mounted path, so a group is rebuilt only when its own
# scripts, keys or files change, not whenever toolset.json does.
set -euo pipefail

src=$1
out=$2
manifest="${src}/groups.json"

for group in $(jq -r 'keys[] | select(startswith("_") | not)' "${manifest}"); do
    dir="${out}/${group}"
    mkdir -p "${dir}/scripts/build"
    cp -R "${src}/scripts/helpers" "${dir}/scripts/helpers"

    jq -r --arg g "${group}" '.[$g].scripts[]' "${manifest}" >"${dir}/scripts.txt"
    while read -r script; do
        cp "${src}/scripts/build/${script}.sh" "${dir}/scripts/build/"
    done <"${dir}/scripts.txt"

    for file in $(jq -r --arg g "${group}" '.[$g].files[]' "${manifest}"); do
        [[ -e "${src}/${file}" ]] || { echo "${group}: no such file: images/${file}" >&2; exit 1; }
        mkdir -p "${dir}/$(dirname "${file}")"
        cp -R "${src}/${file}" "${dir}/${file}"
    done

    # The toolset slice; a listed key missing from toolset.json is an error.
    jq --arg g "${group}" --slurpfile m "${manifest}" '
        . as $t
        | reduce $m[0][$g].keys[] as $k ({};
            if $k | startswith("pins.") then
                ($k | ltrimstr("pins.")) as $p
                | if $t.pins | has($p) then .pins[$p] = $t.pins[$p]
                  else error("\($g): toolset.json has no pins.\($p)") end
            elif $t | has($k) then .[$k] = $t[$k]
            else error("\($g): toolset.json has no \($k)") end)
    ' "${src}/toolset.json" >"${dir}/toolset.json"

    echo "${group}: $(tr '\n' ' ' <"${dir}/scripts.txt")"
done
