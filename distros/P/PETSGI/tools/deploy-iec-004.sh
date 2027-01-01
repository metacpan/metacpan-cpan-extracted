#!/usr/bin/env bash
# Reference VPS rollout only. Default prints intended actions; --apply performs them.
set -euo pipefail
cd "$(dirname "$0")/.."
root=/var/www/petsgi
cache=/var/cache/petsgi-iec
conf=/etc/apache2/conf-available/petsgi-iec-004-locations.conf
vhosts=(/etc/apache2/sites-available/petsgi.conf /etc/apache2/sites-available/petsgi-ssl.conf)
case ${1:-} in
  "") printf 'Dry run: build web, back up CGI/library/site, SQLite guestbook and both vhosts; install sources and CGI routes at %s; create bounded cache %s; migrate guestbook; configtest and reload Apache. No firmware changes.\n' "$root" "$cache"; exit ;;
  --apply) ;;
  *) echo "Usage: $0 [--apply]" >&2; exit 2 ;;
esac
[[ $EUID = 0 && -d $root/html && -f $root/guestbook/guestbook.sqlite && -f $root/santa/good-list.sqlite ]]
for v in "${vhosts[@]}"; do [[ -f $v ]]; done
umask 077
backup=$(mktemp -d /root/petsgi-checkpoints/iec-004-deploy.XXXXXX)
echo "Backup: $backup"
tar -C "$root" -czf "$backup/site-files.tar.gz" lib cgi-bin html
cp -a "${vhosts[@]}" "$backup/"
[[ ! -f $conf ]] || cp -a "$conf" "$backup/"
sqlite3 "$root/guestbook/guestbook.sqlite" ".backup '$backup/guestbook.sqlite'"
sqlite3 "$root/santa/good-list.sqlite" ".backup '$backup/santa.sqlite'"
install -d -m0700 -o www-data -g www-data "$cache"
perl tools/build-web.pl
# Keep prior downloads and Perl128 binary distribution files. No --delete.
rsync -a lib/ "$root/lib/"
rsync -a cgi-bin/ "$root/cgi-bin/"
rsync -a web/public/ "$root/html/"
# Curated pure-Perl examples are generated separately from the CPAN source.
if [[ -f standalone/SHA256SUMS ]]; then
    ( cd standalone && sha256sum -c SHA256SUMS )
    for file in standalone/*.cgi; do
        name=${file##*/}
        if [[ -f $root/cgi-bin/standalone/$name ]]; then
            install -m0755 "$file" "$root/cgi-bin/standalone/$name"
        fi
        install -m0644 "$file" "$root/html/downloads/standalone/$name"
    done
    install -m0644 standalone/SHA256SUMS "$root/html/downloads/standalone/SHA256SUMS"
fi
# Explicit administrator-selected origins, never incoming Host header.
{
    echo '<LocationMatch "^/cgi-bin/[^/]+/meatloaf/">'
    echo "    SetEnv PETSGI_IEC_CACHE $cache"
    echo '</LocationMatch>'
    for target in c64 c128; do
        for kind in santa guestbook; do
            printf '<Location "/cgi-bin/%s/meatloaf/%s.cgi">\n' "$target" "$kind"
            printf '    SetEnv PETSGI_MEATLOAF_URL http://petsgi.org/cgi-bin/%s/meatloaf/%s.cgi\n' "$target" "$kind"
            if [[ $kind = santa ]]; then
                echo "    SetEnv PETSGI_SANTA_DB $root/santa/good-list.sqlite"
            else
                echo "    SetEnv PETSGI_GUESTBOOK_DB $root/guestbook/guestbook.sqlite"
            fi
            echo '</Location>'
        done
    done
} > "$backup/locations.conf"
install -m0644 "$backup/locations.conf" "$conf"
python3 - "$conf" "${vhosts[@]}" <<'PY'
import pathlib,sys
directive="    Include "+sys.argv[1]
for name in sys.argv[2:]:
    p=pathlib.Path(name)
    text=p.read_text()
    if directive not in text:
        assert text.count("</VirtualHost>")==1
        p.write_text(text.replace("</VirtualHost>",directive+"\n</VirtualHost>"))
PY
if ! apache2ctl configtest; then
    for v in "${vhosts[@]}"; do cp -a "$backup/$(basename "$v")" "$v"; done
    [[ ! -f $backup/$(basename "$conf") ]] || cp -a "$backup/$(basename "$conf")" "$conf"
    echo "Apache configuration reverted; files backed up at $backup" >&2
    exit 1
fi
runuser -u www-data -- perl -I"$root/lib" -MPETSGI::App::Guestbook -e 'PETSGI::App::Guestbook->new(db=>$ARGV[0])->initialize' "$root/guestbook/guestbook.sqlite"
systemctl reload apache2
echo "Deployment completed; backups retained at $backup"
