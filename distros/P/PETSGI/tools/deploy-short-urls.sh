#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
conf=/etc/apache2/conf-available/petsgi-short-urls.conf
vhosts=(/etc/apache2/sites-available/petsgi.conf /etc/apache2/sites-available/petsgi-ssl.conf)
if [[ "$*" != --apply ]]; then
    printf 'Will generate short-URL mapping, back up both Apache vhosts, include it in both, test configuration, and reload. No certificate or firmware changes.\n'
    exit 0
fi
[[ $EUID == 0 ]]
umask 077
backup=$(mktemp -d /root/petsgi-checkpoints/short-urls.XXXXXX)
printf 'Backup: %s\n' "$backup"
cp -a /etc/apache2/sites-available/petsgi.conf /etc/apache2/sites-available/petsgi-ssl.conf "$backup/"
if [[ -e $conf ]]; then cp -a "$conf" "$backup/"; fi
restore() {
    cp -a "$backup/petsgi.conf" /etc/apache2/sites-available/petsgi.conf
    cp -a "$backup/petsgi-ssl.conf" /etc/apache2/sites-available/petsgi-ssl.conf
    if [[ -e "$backup/petsgi-short-urls.conf" ]]; then cp -a "$backup/petsgi-short-urls.conf" "$conf"; else rm -f "$conf"; fi
    apache2ctl configtest && systemctl reload apache2
}
trap 'restore' ERR
perl tools/build-short-aliases.pl >"$backup/new.conf"
install -m0644 "$backup/new.conf" "$conf"
python3 - "$conf" /etc/apache2/sites-available/petsgi.conf /etc/apache2/sites-available/petsgi-ssl.conf <<'PY'
from pathlib import Path
import sys
directive="    Include "+sys.argv[1]
for name in sys.argv[2:]:
    p=Path(name)
    s=p.read_text()
    if directive not in s:
        assert s.count("</VirtualHost>")==1
        p.write_text(s.replace("</VirtualHost>",directive+"\n</VirtualHost>"))
PY
apache2ctl configtest
systemctl reload apache2
trap - ERR
