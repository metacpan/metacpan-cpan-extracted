# P2P::qBittorrent

Perl client for the qBittorrent WebUI API v2.

## Synopsis

```perl
use v5.36;
use P2P::qBittorrent;

my $qbt = P2P::qBittorrent->new(
    username => 'admin',       # optional if localhost auth bypass is enabled
    password => 'secret',
    host     => 'localhost',   # default
    port     => 8080,          # default
    scheme   => 'http',        # default
);

$qbt->add($magnet_uri, category => 'movies');

for my $torrent ($qbt->torrents(filter => 'downloading')->@*) {
    say $torrent->name, ' (', $torrent->state, ')';
    for my $file ($torrent->files->@*) {
        say '  ', $file->name;
    }
}
```

## Development

```sh
perl Makefile.PL
make
make test
```

To build a CPAN tarball:

```sh
make manifest
make distcheck
make dist
```

## License

MIT License. See [LICENSE](LICENSE).
