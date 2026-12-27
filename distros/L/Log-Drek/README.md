# Log-Drek

One function for logging to syslog, with nothing to set up.

```perl
use Log::Drek 'log_drek', { ident => 'exampled' };

log_drek( 'info', 'started' );
log_drek( 'err', 'could not read the config' );

# with a number for telling what belongs together
log_drek( 'info', 'request took 3 seconds', 42 );

# under some other name, just for this one
log_drek( 'info', 'worker started', undef, 'exampled-www' );

# and have it all printed to STDERR as well
Log::Drek::also_print(1);
```

- There is no object, no config, and nothing to open or close.
- The name and facility to log as are set when it is imported, for just that
  package, and can be changed for a single message.
- Messages can be printed as well as logged, for when someone is watching.
- Logging never dies. If syslog can not be reached, the message goes to STDERR.

It uses only what comes with Perl.

Created this as I got tired of copying this basically between everything I write.

## Install

Requires Perl 5.10 or newer.

### From source

```shell
perl Makefile.PL
make
make test
make install
```

### FreeBSD

```shell
pkg install p5-App-cpanminus
cpanm Log::Drek
```

### Debian

```shell
apt-get install cpanminus
cpanm Log::Drek
```

## Documentation

- `perldoc Log::Drek`

## License

GNU General Public License, version 2 or (at your option) any later version.
See [LICENSE](LICENSE).
