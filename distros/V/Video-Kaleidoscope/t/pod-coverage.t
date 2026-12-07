#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

unless ( $ENV{RELEASE_TESTING} ) {
    plan( skip_all => "Author tests not required for installation" );
}

# Ensure a recent version of Test::Pod::Coverage
my $min_tpc = 1.08;
eval "use Test::Pod::Coverage $min_tpc";
plan skip_all => "Test::Pod::Coverage $min_tpc required for testing POD coverage"
    if $@;

# Test::Pod::Coverage doesn't require a minimum Pod::Coverage version,
# but older versions don't recognize some common documentation styles
my $min_pc = 0.18;
eval "use Pod::Coverage $min_pc";
plan skip_all => "Pod::Coverage $min_pc required for testing POD coverage"
    if $@;

# Over lib/, not blib/: all_pod_coverage_ok walks blib when it is there, and
# blib/arch may hold what a build writes for another extension to read,
# which has no POD and is not this dist's to document. What a thread is not to copy is no part of what a caller uses.
my @modules = all_modules('lib');
plan tests => scalar @modules;
pod_coverage_ok($_, { also_private => [qr/\ACLONE_SKIP\z/] }) for @modules;
