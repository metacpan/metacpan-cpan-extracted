# SimpleDNSPlus

A Perl client for the HTTP API of [Simple DNS Plus](https://simpledns.plus/), the DNS server
for Windows. The module itself runs on any platform.

Simple DNS Plus has had two HTTP APIs: the command style of versions 5.0 to 8.0 (v. 1, plain
text and XML) and the REST style of versions 8.0 and later (v. 2, JSON). This module gives
one interface over both, for every server from 5.0 to 9.1:

- the operations, their arguments and what they return have the names of the current API,
  so whoever knows the HTTP API knows what to expect;
- the same code works against every server version: what a server lacks is translated into
  what it has where that is possible;
- where it is not possible, the call fails with a clear error before anything is sent, and
  `supports` says so beforehand.

## Example

```perl
use SimpleDNSPlus;

my $dns = SimpleDNSPlus->new(
  url      => 'http://dns.example.net:8053',
  username => 'admin',
  password => 'secret',
);

say 'Simple DNS Plus ', $dns->server_version;

for my $zone ($dns->zones(type => 'primary')) {
  say $zone->{Name};
}

$dns->create_zone('example.com');
$dns->add_record('example.com', Name => 'www.example.com', Type => 'A', Data => '192.0.2.1');
say "$_->{Name} $_->{Type} $_->{Data}" for $dns->records('example.com');

# The addresses of a host, whose zone the server finds
$dns->update_host('home.example.com', '203.0.113.7', ttl => 300);

# What a version does not have can be asked about first
$dns->suspend_zone('example.com') if $dns->supports('suspend_zone');

# Anything else in the HTTP API, as its documentation writes it
my $config = $dns->request(GET => '/getconfig')->text;
```

A call that fails dies with an object that says what went wrong:

```perl
my $created = eval { $dns->create_zone('example.com'); 1 };
if (!$created) {
  my $error = $@;
  die $error if !ref $error || !$error->isa('SimpleDNSPlus::Error::HTTP');
  warn 'The server answered ', $error->status, ': ', $error->body;
}
```

## Installation

From CPAN:

```
cpanm SimpleDNSPlus
```

From a copy of this repository:

```
perl Makefile.PL
make
make test
make install
```

It needs Perl 5.14 or later, LWP::UserAgent 6 and URI. What else it uses comes with Perl. A
server reached over HTTPS needs LWP::Protocol::https as well.

## What works on which version

| | 5.0 | 5.1 | 5.2 | 5.3 | 6.0 | 8.0 | 9.1 |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| Zones: list, read, create, change, delete | yes | yes | yes | yes | yes | yes | yes |
| Zone files, records, the addresses of a host | yes | yes | yes | yes | yes | yes | yes |
| Statistics, clearing the cache | yes | yes | yes | yes | yes | yes | yes |
| Suspending and resuming a zone, zone groups | - | yes | yes | yes | yes | yes | yes |
| Comments on records | - | yes | yes | yes | yes | yes | yes |
| The stored versions of a zone | - | - | - | - | yes | yes | yes |
| Server options, IP blocking, plug-ins | - | - | - | - | - | yes | yes |
| DNSSEC keys and signing | - | - | - | - | - | yes | yes |
| Basic authentication | yes | yes | yes | yes | yes | yes | yes |
| Digest authentication, HTTPS | - | - | - | yes | yes | yes | yes |

The whole of it, operation by operation, is in the module's documentation:

```
perldoc SimpleDNSPlus
perldoc SimpleDNSPlus::Compatibility
```

`SimpleDNSPlus::Compatibility` also says what the module does itself where a server cannot,
and what stays different between versions whatever the module does. It was written from what
one installation of each of the seven versions above answered; the module is tested against all
of them.

## Development

[CONTRIBUTING.md](https://github.com/Zarabozo/SimpleDNSPlus/blob/main/CONTRIBUTING.md) says
how the tests are run, with and without a server. Bugs and requests go to the
[issues of the repository](https://github.com/Zarabozo/SimpleDNSPlus/issues).

## License

This software is copyright (c) 2026 by Francisco Zarabozo.

This is free software; you can redistribute it and/or modify it under the same terms as the
Perl 5 programming language system itself. See [LICENSE](LICENSE).

Simple DNS Plus is a product of JH Software ApS, which is not involved in this module.
