# Baphomet

The galla are the demons of Kur, the underworld. They answer to no bribe and
accept no gift... they exist to seize the condemned and drag them below, where
Ereshkigal rules.

In the world above, Baphomet is a log watcher in the same family as
fail2ban or Sagan, and the accuser half of a pair whose punisher half is
[Ereshkigal](https://github.com/LilithSec/Ereshkigal). A `baphomet` manager
daemon looses one `galla` worker per kur configured. Each galla follows the
log files of its kur, parses the lines, reads them against its rules like
omen tablets, and counts the offenses of each IP.

An IP that racks up `max_score` offenses within `find_time` seconds is
seized and banished to Kur... a ban request sent to the Ereshkigal manager
socket, aimed at the kur of the same name over there. Ereshkigal does the
firewalling. Baphomet never touches a firewall itself.

That is the accuser. The same galla is also a log analysis engine, in the
family of Sagan and Wazuh... a rule may detect in place of banishing,
counting any subject and raising a triageable alert to the EVE event
stream. Ban or detect is one gate's difference. See
[docs/log-analysis.md](docs/log-analysis.md).

Watching sshd looks like this in `/usr/local/etc/baphomet/config.toml`...

```toml
# the base kur config for sshd
[kur.sshd]
max_score=5
ban_time=300
# a watcher... authlog is just a freeform name
[kur.sshd.authlog]
log="/var/log/auth.log"
parser="bsd_syslog"
rule="syslog/sshd"
```

...and running it looks like this...

```shell
# loose the galla
baphomet start

# see what they are up to
baphomet status --all

# the IPs being counted toward a banishment, and who Kur already holds
baphomet accused
baphomet banished

# the banishment history... when, which kur, which IP, by which rule
baphomet ledger --since 7d

# verify the rules pass their own embedded tests
baphomet check_rules

# poke a single log line at a rule while writing one
baphomet test_line --rule syslog/sshd 'Jul 12 08:15:50 mail01 sshd[1]: Invalid user foo from 1.2.3.4'
```

Rules are YAML files carrying their own positive and negative tests, which
are run at load time... a rule that fails its own tests refuses to load.
See [docs/rules.md](docs/rules.md) for writing them.

## Install

Requires Perl 5.40 or newer, and a running
[Ereshkigal](https://github.com/LilithSec/Ereshkigal) for the bans to go
anywhere. Fuller notes, optional extras included, live in
[docs/install.md](docs/install.md).

### From source

Dependencies are declared in Makefile.PL, so with
[cpanminus](https://metacpan.org/pod/App::cpanminus)...

```shell
# Makefile.PL itself needs this one before it can say what else is wanted
cpanm File::ShareDir::Install
cpanm --installdeps .
perl Makefile.PL
make
make test
make install
```

The shipped rules install into the dist share dir... see
[docs/install.md](docs/install.md#from-source) for overriding them.

### FreeBSD

```shell
pkg install p5-App-Cmd p5-Error-Helper p5-File-ShareDir p5-File-ShareDir-Install \
    p5-JSON-MaybeXS p5-Net-Patricia p5-Net-Server p5-Path-Tiny p5-POE \
    p5-Ref-Util p5-Regexp-IPv6 p5-Text-CSV_XS p5-YAML-LibYAML p5-App-cpanminus
cpanm TOML::Tiny Log::Drek Log::Munger Log::Parser Log::Gate \
    POE::Component::Server::JSONUnix POE::Wheel::ExtendedFollowTail \
    POE::Wheel::Run::DaemonHelper Ereshkigal App::Baphomet
```

Startup script for running at boot [rc/freebsd/baphomet](rc/freebsd/baphomet).

### Debian

```shell
apt-get install libapp-cmd-perl libfile-sharedir-perl libfile-sharedir-install-perl \
    libjson-maybexs-perl libnet-patricia-perl libnet-server-perl libpath-tiny-perl \
    libpoe-perl libref-util-perl libregexp-ipv6-perl libtext-csv-xs-perl \
    libtoml-tiny-perl libyaml-libyaml-perl cpanminus
cpanm Error::Helper Log::Drek Log::Munger Log::Parser Log::Gate \
    POE::Component::Server::JSONUnix POE::Wheel::ExtendedFollowTail \
    POE::Wheel::Run::DaemonHelper Ereshkigal App::Baphomet
```

Startup script for running at boot
[rc/systemd/baphomet.service](rc/systemd/baphomet.service).

## License

GNU General Public License, version 2 or (at your option) any later
version... see [COPYING](COPYING). The shipped rules are derived from the
filters of [fail2ban](https://github.com/fail2ban/fail2ban) and the rules of
[Sagan](https://github.com/quadrantsec/sagan-rules), both under GPLv2.

## Documentation

The descent continues in [docs/index.md](docs/index.md).

Also...

- `perldoc App::Baphomet`
- `perldoc App::Baphomet::Galla`
- `perldoc App::Baphomet::Config`
- `perldoc App::Baphomet::Rules`
- `perldoc App::Baphomet::Rule`
- `perldoc Log::Gate`
- `perldoc Log::Parser`
