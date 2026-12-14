#!/bin/bash
# Temurin JDKs .java.versions from Adoptium's apt repository (signing key
# checked against .pins.adoptium.fingerprint), linked into the tool cache as
# setup-java expects; Ant (noble), Maven and Gradle (pinned, SHA-256)
# (upstream: install-java-tools.sh).
#
# JAVA_HOME (default .java.default), JAVA_HOME_<v>_X64, ANT_HOME, GRADLE_HOME
# and M2-free PATH come from the Dockerfile's ENV; this script checks that the
# JDK directories they name exist.
# Differences from upstream: Maven and Gradle are pinned instead of resolved
# as latest; /usr/lib/jvm is not made world-writable.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

key=/usr/share/keyrings/adoptium.gpg
download_with_retry https://packages.adoptium.net/artifactory/api/gpg/key/public /tmp/adoptium.asc >/dev/null
check_gpg_fingerprint /tmp/adoptium.asc "$(get_toolset_value '.pins.adoptium.fingerprint')"
gpg --dearmor < /tmp/adoptium.asc > "${key}"
echo "deb [signed-by=${key}] https://packages.adoptium.net/artifactory/deb/ noble main" > /etc/apt/sources.list.d/adoptium.list
apt-get update

default=$(get_toolset_value '.java.default')
toolcache="${AGENT_TOOLSDIRECTORY:?}/Java_Temurin-Hotspot_jdk"
for v in $(get_toolset_value '.java.versions[]'); do
    apt-get install -y "temurin-${v}-jdk"
    jdk="/usr/lib/jvm/temurin-${v}-jdk-amd64"
    "${jdk}/bin/java" -version

    # Tool cache entry, named as upstream does (e.g. 17.0.21-2, 8.0.514-1).
    full=$(grep '^SEMANTIC' "${jdk}/release" | cut -d= -f2 | tr -d '"' | tr '+' '-' || true)
    [[ -z "${full}" ]] && full=$("${jdk}/bin/java" -fullversion 2>&1 | tr -d '"' | tr '+' '-' | awk '{print $4}')
    [[ "${full}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+ ]] && full=$(sed -E 's/\.[0-9]+-/-/' <<<"${full}")
    [[ "${full}" =~ ^[0-9]+- ]] && full=$(sed -E 's/-/.0-/' <<<"${full}")
    [[ "${full}" =~ ^[0-9]+\.[0-9]+- ]] && full=$(sed -E 's/-/.0-/' <<<"${full}")
    mkdir -p "${toolcache}/${full}"
    ln -sfn "${jdk}" "${toolcache}/${full}/x64"
    touch "${toolcache}/${full}/x64.complete"
done
chown -R runner:runner "${toolcache}"
update-java-alternatives -s "temurin-${default}-jdk-amd64"

rm -f /etc/apt/sources.list.d/adoptium.list "${key}" /tmp/adoptium.asc

apt-get install -y --no-install-recommends ant ant-optional
ant -version

maven=$(get_toolset_value '.pins.maven.version')
if [[ "${maven%%.*}" != "$(get_toolset_value '.java.maven')" ]]; then
    echo "pins.maven.version ${maven} is not Maven $(get_toolset_value '.java.maven') (.java.maven)" >&2
    exit 1
fi
archive=$(download_with_retry "https://archive.apache.org/dist/maven/maven-${maven%%.*}/${maven}/binaries/apache-maven-${maven}-bin.zip")
verify_sha256 "${archive}" "$(get_toolset_value '.pins.maven.sha256')"
unzip -qq -d /usr/share "${archive}"
ln -sf "/usr/share/apache-maven-${maven}/bin/mvn" /usr/bin/mvn
rm -f "${archive}"
mvn --version

gradle=$(get_toolset_value '.pins.gradle.version')
archive=$(download_with_retry "https://services.gradle.org/distributions/gradle-${gradle}-bin.zip")
verify_sha256 "${archive}" "$(get_toolset_value '.pins.gradle.sha256')"
unzip -qq -d /usr/share "${archive}"
ln -sf "/usr/share/gradle-${gradle}/bin/gradle" /usr/bin/gradle
rm -f "${archive}"
if [[ "${GRADLE_HOME:-}" != "/usr/share/gradle-${gradle}" ]]; then
    echo "GRADLE_HOME (${GRADLE_HOME:-unset}) does not match pins.gradle.version ${gradle}" >&2
    exit 1
fi
gradle --version --no-daemon
