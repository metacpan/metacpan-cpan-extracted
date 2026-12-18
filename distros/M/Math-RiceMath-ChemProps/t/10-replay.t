package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Replay qw(read_results replay_row FUNCTION_NAMES);

# Skip with the reason when the native results file is not named; the gate sets it.
plan( skip_all => 'RICEMATH_CHEM_PROPS_RESULTS is not set: native replay skipped' )
    if !defined $ENV{RICEMATH_CHEM_PROPS_RESULTS};

# Given the native fixture results, when each R line is replayed through the
# public subs, then status, result bits and detail field are equal.
my ( $end, $lines ) = read_results();
my ( @differences, %seen );
my $count = 0;
for my $line ( @{$lines} ) {
    my ( $tag, $type, $number, $case, $args, $bits, $status, $detail ) = split /\t/msx, $line;
    if ( ( $tag // q{} ) ne 'R' || !defined $detail ) {
        push @differences, 'bad line: ' . substr $line, 0, 120;
        next;
    }
    $count++;
    $seen{"$type $number"}++;
    my @got = replay_row( $type, $number, $args );
    next if $got[0] == $status && $got[2] eq $detail && $got[1] eq $bits;
    push @differences,
        "$type function $number case $case: native status $status field $detail bits $bits;"
        . " perl status $got[0] field $got[2] bits $got[1]";
}
note( "replayed $count R lines; END says $end; differences " . scalar @differences );
note($_) for @differences[ 0 .. ( $#differences < 9 ? $#differences : 9 ) ];
is( \@differences, [],   'every R line has equal status, bits and detail field' );
is( $count,        $end, 'the R count equals END' );
my @names   = FUNCTION_NAMES();
my @missing = grep {
    my $t = $_;
    grep { !$seen{"$t $_"} } 1 .. $#names
} qw(f64 f32);
is( \@missing, [], 'every function has a line for f64 and f32' );

# Given the variable unset, when the results are read, then it dies naming it.
{
    local $ENV{RICEMATH_CHEM_PROPS_RESULTS} = undef;
    like( dies { read_results() }, qr/RICEMATH_CHEM_PROPS_RESULTS/msx, 'unset variable is named' );
}
done_testing;

1;
