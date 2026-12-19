use strict;
use warnings;
use Test::More;
use Config;
use Time::Zone;

# Unit tests for Time::Zone::_zoneinfo_candidates($osname, $prefix): the zone
# file directories to search, before any existence check (GH#176).

sub candidates { [Time::Zone::_zoneinfo_candidates(@_)] }

my @unix = ('/usr/share/zoneinfo', '/usr/lib/zoneinfo', '/usr/share/lib/zoneinfo');

# The three usual Unix directories always come first, in this order.
is_deeply(candidates('linux', undef), \@unix, 'linux, undefined prefix: the Unix directories only');
is_deeply(candidates('linux', ''), \@unix, 'linux, empty prefix: the prefix is skipped');
is_deeply(candidates('darwin', undef), \@unix, 'darwin: the same Unix directories');

# Perl's prefix adds $prefix/share/zoneinfo after them.
is_deeply(candidates('linux', '/opt/perl'), [@unix, '/opt/perl/share/zoneinfo'],
    'a prefix adds its share/zoneinfo last');
my $termux = '/data/data/com.termux/files/usr';
is_deeply(candidates('android', $termux), [@unix, "$termux/share/zoneinfo"],
    'Termux: the prefix share/zoneinfo is searched');

# A prefix whose directory is already listed adds no duplicate.
is_deeply(candidates('linux', '/usr'), \@unix, 'prefix /usr: no duplicate /usr/share/zoneinfo');

# The Haiku system data directory is added on Haiku only, last.
is_deeply(candidates('haiku', undef), [@unix, '/boot/system/data/zoneinfo'],
    'haiku: the system data directory is searched');
is_deeply(candidates('haiku', '/boot/system'),
    [@unix, '/boot/system/share/zoneinfo', '/boot/system/data/zoneinfo'],
    'haiku with a prefix: prefix directory, then the system data directory');
for my $os (qw(linux android darwin freebsd MSWin32 Haiku)) {
    ok(!(grep { $_ eq '/boot/system/data/zoneinfo' } @{ candidates($os, '/usr') }),
        "$os: no Haiku directory");
}

# No duplicates, whatever the input.
for my $case (['linux', '/usr'], ['haiku', '/boot/system'], ['android', $termux]) {
    my %seen;
    is(scalar(grep { $seen{$_}++ } @{ candidates(@$case) }), 0, "@$case: no duplicate entry");
}

# The module searches the list for the host it runs on.
is_deeply(\@Time::Zone::ZONEINFO_DIRS, candidates($^O, $Config{prefix}),
    '@ZONEINFO_DIRS is the list for $^O and $Config{prefix}');

done_testing;
