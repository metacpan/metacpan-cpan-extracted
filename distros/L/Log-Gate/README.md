# Log-Gate

Takes a log line down a list of gates and says if it is worth caring about.
Each gate asks one thing... is it from sshd, does the message match, is the
address outside the country, has this account been seen from three places in
ten minutes... and any of them can turn the line away. What is left at the
bottom is a match, with whatever the gates found in it.

```perl
use Log::Gate       qw( bind_rule_gates walk_offense );
use Log::Gate::Rule ();
use Log::Parser     ();

my $rule = Log::Gate::Rule->new(
    'name'       => 'guesses',
    'type'       => 'syslog',
    'rule_gates' => [
        { 'daemons'        => ['sshd'] },
        { 'message_regexp' => ['^Invalid user (?<USER>\S+) from %%%%SRC%%%%'] },
        { 'limit'          => { 'by' => 'SRC', 'count' => 1, 'seconds' => 300 } },
    ],
);
my $bound = bind_rule_gates( $rule->rule_gates, {}, 'The rule "guesses"' );

while ( my $line = <STDIN> ) {
    my $parsed = Log::Parser::parse( 'syslog', $line );
    foreach my $offense ( @{ $rule->walk_line( $bound, $parsed ) } ) {
        if ( walk_offense( $bound, $offense ) ) {
            print $offense->{data}{USER} . ' from ' . $offense->{data}{SRC} . "\n";
        }
    }
}
```

The list is plain data, so it can as well come from YAML or JSON.

It only gives the verdict. Following the logs, keeping what should outlive the
process, and doing something about a match are up to you.

## The gates

- picking lines :: daemons, module, level, method, status, gate, condition,
  keywords, ignore, ignore_regexp, fresh, startup
- making the match :: message_regexp, match, stages
- reading and rewriting fields :: message_json, mungers, extract, normalize,
  epoch, digest, forwarded, network
- joining lines :: capture, capture_regexp, key, track, tracked, not_tracked
- judging a address or account :: address, country, asn, dnsbl, reverse_dns,
  travel, account, active_time
- how often and how many :: after, limit, sample, sum, concurrent, beacon,
  novel, weigh
- leaving word for another rule :: mark, unmark, marked, not_marked, sequence

Each is a module, so `perldoc Log::Gate::country` has what `country` takes.
The `gate` and `condition` gates are close to the detections of
[Sigma](https://sigmahq.io/)... named selections, `1 of them`, and values
decoded before they are compared. `perldoc Log::Gate::Predicate` has those.

A gate that has to look something up, such as `country`, is handed what does
the looking up when the list is bound, so no database or resolver is forced on
you.

## Your own gates

A gate is a module under `Log::Gate::` named as it is written in a list. Put
`Log/Gate/long_value.pm` anywhere Perl looks and `long_value` works, with
nothing to register. `perldoc Log::Gate` has a whole one to start from.

## Install

Requires Perl 5.40 or newer.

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
pkg install p5-File-ShareDir p5-JSON-MaybeXS p5-Net-Patricia p5-Path-Tiny \
    p5-Ref-Util p5-Regexp-IPv6 p5-App-cpanminus
cpanm Log::Gate
```

### Debian

```shell
apt-get install libfile-sharedir-perl libjson-maybexs-perl libnet-patricia-perl \
    libpath-tiny-perl libref-util-perl libregexp-ipv6-perl cpanminus
cpanm Log::Gate
```

## Documentation

- `perldoc Log::Gate`
- `perldoc Log::Gate::Rule`
- `perldoc Log::Gate::Predicate`

## License

GNU General Public License, version 2 or (at your option) any later version.
See [LICENSE](LICENSE).
