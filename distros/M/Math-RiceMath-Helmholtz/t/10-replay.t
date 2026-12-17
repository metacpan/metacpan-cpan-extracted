package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay     ();
use File::Temp qw(tempfile);
use File::Spec ();

my $checkout = File::Spec->catdir( $Bin, File::Spec->updir, File::Spec->updir );
plan skip_all => 'repository checkout required for Rust reference stream'
    if !-e File::Spec->catfile( $checkout, '.git' ) && !$ENV{RICEMATH_HELMHOLTZ_RESULTS};

croak 'RICEMATH_HELMHOLTZ_RESULTS must name the Rust fixture result stream'
    if !$ENV{RICEMATH_HELMHOLTZ_RESULTS};
my ( $rows, $end ) = Replay::read_rows( $ENV{RICEMATH_HELMHOLTZ_RESULTS} );
my ( %seen, $differences );
$differences = 0;

# Given the Rust stream, when every R line is replayed, then status, bits and field agree.
for my $row ( @{$rows} ) {
    my $difference = Replay::compare_call($row);
    note($difference) if defined $difference && $differences++ < 10;
    $seen{ $row->[1] . q{/} . $row->[2] }++;
}
note( scalar @{$rows} . " replayed lines; $differences differences" );
is( $differences, 0, 'all Rust fixture status codes, bits and detail fields agree' );

# Given the stream, when counted, then END agrees and every function has a line.
is( scalar @{$rows}, $end, 'R count equals END' );
for my $precision ( 53, 24 ) {
    for my $number ( 0 .. Replay::function_count() - 1 ) {
        ok( $seen{"$precision/$number"}, "$precision/$number has a fixture line" );
    }
}

# Given an unset variable, when this test is invoked, then it fails naming the variable.
{
    local $ENV{RICEMATH_HELMHOLTZ_RESULTS} = undef;
    my $error = dies {
        my $loaded = do "$Bin/10-replay.t";
        croak $@ if !defined $loaded;
    };
    like( $error, qr/RICEMATH_HELMHOLTZ_RESULTS/xms, 'unset stream variable is fatal and named' );
}

# Given a malformed stream, when read, then missing, repeated or incorrect END is rejected.
for my $case (
    [ q{},              'END is missing' ],
    [ "END 1\n",        'R count differs from END' ],
    [ "END 0\nEND 0\n", 'row after END' ],
    [ "END 0\nR\n",     'row after END' ],
    [ "R\n",            'invalid R line' ],
    )
{
    my ( $fh, $path ) = tempfile( UNLINK => 1 );
    print {$fh} $case->[0] or croak $!;
    close $fh              or croak $!;
    my $error = dies { Replay::read_rows($path); };
    like( $error, qr/\Q$case->[1]\E/xms, $case->[1] );
}

# Given a real row, when its reference bits, code or field change, then replay detects it.
for my $index ( 5, 6, 7 ) {
    my @changed = @{ $rows->[0] };
    $changed[$index] = $index == 5 ? '-' : $index == 6 ? 3 : 'changed';
    ok( defined Replay::compare_call( \@changed ), "detect changed column $index" );
}
done_testing;
1;
