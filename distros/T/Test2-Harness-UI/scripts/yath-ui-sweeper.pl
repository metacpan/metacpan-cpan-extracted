use strict;
use warnings;

our $VERSION = '0.001000';

use Test2::Harness::UI::Config;
use Test2::Harness::UI::Sweeper;

if (grep { m/^-+(h(?:elp)?|\?)$/ } @ARGV) {
    print "Usage: $0 'DSN' ['USER'] ['PASSWORD'] ['INTERVAL']\nDSN is required, sql username and password are optional. INTERVAL is a count and a unit, such as '30 days', and defaults to '10 days'. To give an INTERVAL without a USER or PASSWORD, pass '' for them. Coverage is kept, sessions are swept.\n";
    exit 0;
}

my $dsn = shift @ARGV // die "Must provide a DSN as the first command line argument";
die "Too many arguments. Run $0 --help for usage.\n" if @ARGV > 3;

my ($user, $pass, $interval) = @ARGV;

# Older versions took the last argument as the interval. Refuse those call shapes rather than sweep with the default.
die "'$_' looks like an interval. Give the interval as the fourth argument (pass '' for USER or PASSWORD). Run $0 --help for usage.\n"
    for grep { !defined($interval) && defined($_) && m/^\s*\d+\s*[a-z]/i } $user, $pass;

my $config = Test2::Harness::UI::Config->new(
    dbi_dsn     => $dsn,
    dbi_user    => $user // '',
    dbi_pass    => $pass // '',
    single_user => 1,
    show_user   => 0,
);

my $sweeper = Test2::Harness::UI::Sweeper->new(
    config   => $config,
    interval => $interval // '10 days',
);

$sweeper->sweep(coverage => 0, sessions => 1);
