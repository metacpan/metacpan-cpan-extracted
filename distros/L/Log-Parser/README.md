# Log-Parser

Parses lines from common logs into plain Perl hashes. Hand it a line and the
name of the parser for it, and it hands back the fields, or undef when the
line is not of that format.

```perl
use Log::Parser ();

my $parsed = Log::Parser::parse( 'bsd_syslog',
    'Jul 12 08:15:50 mail01 sshd[123]: Invalid user neti from 192.0.2.7' );

print $parsed->{daemon};     # sshd
print $parsed->{pid};        # 123
print $parsed->{message};    # Invalid user neti from 192.0.2.7
```

Everything is a plain function and nothing is exported.

## Parsers

- syslog :: Any of BSD, IETF, or syslog-ng JSON syslog, worked out per line.
  For when the format is unknown or mixed.
- bsd_syslog :: RFC 3164 syslog, such as a typical `/var/log/auth.log`.
- ietf_syslog :: RFC 5424 syslog.
- json_syslog :: The JSON output of syslog-ng.
- journal :: The systemd journal, as `journalctl -o json` writes it.
- http_access :: HTTP access logs, in the common and combined formats.
- apache_error :: Apache 2.2 and 2.4 error logs.
- nginx_error :: nginx error logs.
- json :: Any log of one JSON object per line, flattened to dotted paths.
- raw :: Anything else, the whole line being the message.

The first five all return the same keys, so code reading one can read any of
them. Each of the rest has keys of its own, listed in the POD of its module,
such as `perldoc Log::Parser::HTTPAccess`.

Much of what is in a log was written by whoever is connecting, and the
parsers are written with that in mind. A client that puts a fake
`, client: ` in a request, for example, can not get the nginx parser to
return an address of its choosing.

## Install

Requires Perl 5.10 or newer.

### From source

```shell
cpanm --installdeps .
perl Makefile.PL
make
make test
make install
```

### FreeBSD

```shell
pkg install p5-JSON-MaybeXS p5-Ref-Util p5-Regexp-IPv6 p5-App-cpanminus
cpanm Log::Parser
```

### Debian

```shell
apt-get install libjson-maybexs-perl libref-util-perl libregexp-ipv6-perl cpanminus
cpanm Log::Parser
```

## Documentation

- `perldoc Log::Parser`

## License

GNU General Public License, version 2 or (at your option) any later version.
See [LICENSE](LICENSE).
