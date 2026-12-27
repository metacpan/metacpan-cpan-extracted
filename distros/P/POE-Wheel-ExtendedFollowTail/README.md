# POE-Wheel-ExtendedFollowTail

A [POE](https://metacpan.org/pod/POE) wheel that follows a set of log files.
It is `POE::Wheel::FollowTail` with the below added.

- It says where each file has been read to, and carries on from there when
  handed that back, so a clean restart neither misses lines nor repeats them.
- It follows a set of files instead of the one.
- Files can be given as globs, which are rechecked as it runs. New files are
  picked up and ones that are gone let go of.

```perl
use POE qw( Wheel::ExtendedFollowTail );

POE::Session->create(
    inline_states => {
        _start => sub {
            $_[HEAP]{tail} = POE::Wheel::ExtendedFollowTail->new(
                Filename   => [ '/var/log/messages', '/jails/*/var/log/messages' ],
                InputEvent => 'got_line',
            );
        },
        got_line => sub {
            my ( $line, $wheel_id, $file ) = @_[ ARG0, ARG1, ARG2 ];
            print $file . ': ' . $line . "\n";
        },
    },
);

POE::Kernel->run;
```

To carry on after a restart, keep what `positions` returns somewhere and pass
it as `Positions` the next time. The synopsis in `perldoc
POE::Wheel::ExtendedFollowTail` is a full example of that. What each event is
sent with and where a file is read from when are in there as well.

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
pkg install p5-POE p5-App-cpanminus
cpanm POE::Wheel::ExtendedFollowTail
```

### Debian

```shell
apt-get install libpoe-perl cpanminus
cpanm POE::Wheel::ExtendedFollowTail
```

## Documentation

- `perldoc POE::Wheel::ExtendedFollowTail`

## License

GNU General Public License, version 2 or (at your option) any later version.
See [LICENSE](LICENSE).
