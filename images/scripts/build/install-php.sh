#!/bin/bash
# PHP .php.versions (8.3, noble's archive, as on hosted) with the hosted
# extension set (pcov installed but disabled, Xdebug enabled), PEAR, snmp,
# Composer and PHPUnit pinned with SHA-256 (upstream: install-php.sh, which
# runs Composer's installer and downloads phpunit-8.phar unpinned).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

extensions=(amqp apcu bcmath bz2 cgi cli common curl dba dev enchant fpm gd gmp igbinary imagick
    interbase intl ldap mbstring memcache memcached mongodb mysql odbc pgsql phpdbg pspell readline
    redis snmp soap sqlite3 sybase tidy xdebug xml xsl yaml zip zmq imap opcache pcov)
for version in $(get_toolset_value '.php.versions[]'); do
    apt-get install -y --no-install-recommends "php${version}" "${extensions[@]/#/php${version}-}"
    phpdismod -v "${version}" pcov
done
apt-get install -y --no-install-recommends php-pear snmp
php --version

composer=$(download_with_retry "https://getcomposer.org/download/$(get_toolset_value '.pins.composer.version')/composer.phar")
verify_sha256 "${composer}" "$(get_toolset_value '.pins.composer.sha256')"
install -m 0755 "${composer}" /usr/bin/composer

phpunit=$(download_with_retry "https://phar.phpunit.de/phpunit-$(get_toolset_value '.pins.phpunit.version').phar")
verify_sha256 "${phpunit}" "$(get_toolset_value '.pins.phpunit.sha256')"
install -m 0755 "${phpunit}" /usr/local/bin/phpunit
rm -f "${composer}" "${phpunit}"

# Composer's global directory, as on hosted (its vendor/bin is on PATH).
install -d -o runner -g runner /home/runner/.composer
composer --version
phpunit --version
