#!/usr/bin/env perl

use strict;
use warnings;
use 5.028;

use FindBin;
use lib "$FindBin::Bin/lib";

use Test2::V0;
use Time::Piece;
use Vcardtidy::Test qw(fixture run_vcardtidy);

# POSIX timezone five hours behind UTC, with no daylight saving.
my $tz = 'EST5';

my $before = gmtime->strftime('%Y-%m-%dT%H%M%SZ');
my $rev    = run_vcardtidy(
    input => fixture('basic.vcf'),
    args  => ['-'],
    env   => { TZ => $tz },
);
my $after = gmtime->strftime('%Y-%m-%dT%H%M%SZ');

is $rev->{exit}, 0, 'vCard tidies in a non-UTC timezone';
my ($stamp) = $rev->{stdout} =~ /^REV:(\d{4}-\d{2}-\d{2}T\d{6}Z)\r$/m;
ok $stamp, 'REV is still written with a UTC timestamp';
cmp_ok $stamp, 'ge', $before, 'REV is not local time labelled as UTC';
cmp_ok $stamp, 'le', $after,  'REV is generated in UTC';

done_testing();
