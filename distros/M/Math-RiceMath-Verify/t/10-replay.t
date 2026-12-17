package main;
use 5.020;
use strict;
use warnings;
use FindBin;
use File::Spec;
use lib "$FindBin::Bin/lib";
use Test2::V0;
use Replay ();
skip_all(q{repository checkout or RICEMATH_VERIFY_RESULTS required})
    if !-e File::Spec->catfile( $FindBin::Bin, q{..}, q{..}, q{.git} )
    && !length( $ENV{RICEMATH_VERIFY_RESULTS} // q{} );

# Given RICEMATH_VERIFY_RESULTS unset or empty, when the path is read, then it dies naming the variable.
like( dies { Replay::results_path( {} ) }, qr/RICEMATH_VERIFY_RESULTS/msx, 'unset' );
like( dies { Replay::results_path( { RICEMATH_VERIFY_RESULTS => q{} } ) },
    qr/RICEMATH_VERIFY_RESULTS/msx, 'empty' );

# Given core argument positions, when mapped to C, then lengths and aliases count and kinds stay intact.
for my $case (
    [ 'check',          1,   'abs',      257 ],
    [ 'first_passing',  513, 'expected', 769 ],
    [ 'growth_fit',     513, 'errors',   769 ],
    [ 'write_summary',  1,   'axis',     769 ],
    [ 'write_markdown', 1,   'lo',       1281 ],
    [ 'check',          1,   'unknown',  1 ],
    [ 'growth_fit',     2,   '-',        2 ],
    [ 'parse_table',    3,   '-',        3 ],
    [ 'read_file',      4,   '-',        4 ],
    [ 'check',          0,   '-',        0 ],
    )
{
    my ( $name, $status, $field, $expected ) = @{$case};
    is( Replay::c_status( $name, $status, $field ), $expected, "C status $name $status $field" );
}

# Given the fixture results file, when each R line runs through the public subs, then status, bits and field agree.
my $path = Replay::results_path( \%ENV );
my ( $count, $end, $unbound, @differences, %seen, %replayed );
my $translated = 0;
for my $line ( Replay::read_lines($path) ) {
    chomp $line;
    die "data after END\n" if defined $end;
    if ( $line =~ /\AEND\ (\d+)\z/msx ) { $end = $1; next }
    my ( $tag, $type, $function, $id, $input, $output, $status, $field ) = split /\t/msx, $line;
    die "bad line $line\n" if !defined $field || $tag ne 'R';
    $count++;
    $seen{$function}++;
    my $name = ( Replay::names() )[$function];
    if ( !Replay::is_bound($name) ) { $unbound++; next }
    $replayed{$function}++;
    my @got             = Replay::run_line( $type, $function, $input );
    my $expected_status = Replay::c_status( $name, $status, $field );
    $translated++ if $expected_status != $status;
    my @want = ( $expected_status, $output, $field );
    next if "@got" eq "@want";
    push @differences, "$id $name $type got [@got] want [@want]";
}

# Given the file, when counted, then the R count equals END and every function has a line.
is( $count, $end, 'R lines equal END' );
is( [ sort { $a <=> $b } keys %seen ],
    [ 0 .. scalar( () = Replay::names() ) - 1 ],
    'every function has a line'
);
my @bound
    = grep { Replay::is_bound( ( Replay::names() )[$_] ) } 0 .. scalar( () = Replay::names() ) - 1;
is( [ sort { $a <=> $b } keys %replayed ], \@bound, 'every bound function was replayed' );
is( $unbound,                              1115,    'only the known unbound rows were skipped' );
is( $translated, 167, 'only the known C parameter positions were translated' );
note "replayed lines: ", $count - $unbound, ' of ', $count,
    "; lines of unbound functions: $unbound";
note "differences: ", scalar @differences;
note $_ for @differences[ 0 .. ( @differences > 10 ? 9 : $#differences ) ];
is( scalar @differences, 0, 'every replayed line has the same status, bits and field' );
done_testing;
1;
