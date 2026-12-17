#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use System::InvAndConf;
use System::InvAndConf::Test qw(report_ok);

# Collects this host for real, so only when asked, and holds every
# section of the report to what it declares. Run on each OS supported,
# as fixtures only have what was thought of.
plan( skip_all => 'set SYSTEM_INVANDCONF_LIVE to collect this host' ) if !$ENV{SYSTEM_INVANDCONF_LIVE};

my $report = System::InvAndConf->collect;
report_ok( $report, 'what this host gives is what its sections declare' );
diag( $_ . ' failed: ' . $report->{errors}{$_} ) foreach sort( keys( %{ $report->{errors} // {} } ) );

done_testing;
