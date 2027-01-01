#!/bin/bash
# Install only this distribution and its generated portal pages.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
assets=$(realpath "${1:?Usage: deploy.sh prepared-assets-directory}")
site=/var/www/petsgi
conf=/etc/apache2/sites-available/petsgi.conf
( cd "$assets"; sha256sum -c SHA256SUMS; test -f manifest.json; test -f index.html )
install -d -m 755 "$site/perl128"
release=$(mktemp -d "$site/perl128/release-0.03-XXXXXXXX")
chmod 755 "$release"
cp -a "$assets"/. "$release"/
chown -R root:root "$release"
find "$release" -type f -exec chmod 644 {} +
link="$site/perl128/.next-$$"
ln -s "$release" "$link"
mv -Tf "$link" "$site/perl128/current"
install -m 755 "$repo/cgi-bin/perl128.cgi" "$site/cgi-bin/perl128.cgi"
# Scoped alias, including the uppercase spelling produced by Commodore BASIC.
# Existing /cgi-bin/ and all other virtual hosts are unchanged.
if ! grep -qF 'ScriptAliasMatch "(?i)^/perl128[.]cgi' "$conf"; then
    cp -p "$conf" "$release/petsgi.conf.before"
    sed -i '/^[[:space:]]*ScriptAlias \/cgi-bin\//i\    ScriptAliasMatch "(?i)^/perl128[.]cgi(/.*)?$" "/var/www/petsgi/cgi-bin/perl128.cgi$1"' "$conf"
    if ! grep -qF 'ScriptAliasMatch "(?i)^/perl128[.]cgi' "$conf" || ! apache2ctl configtest; then
        cp -p "$release/petsgi.conf.before" "$conf"
        exit 1
    fi
    systemctl reload apache2
fi
for page in index.html c128/meatloaf/index.html devices/meatloaf/index.html c64/meatloaf/index.html c64u/meatloaf/index.html vic20/meatloaf/index.html shared-hosting/index.html about-for-ai.md llms.txt; do
    install -m 644 "$repo/web/public/$page" "$site/html/$page"
done
echo "Deployed $release"
