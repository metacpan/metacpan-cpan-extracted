package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Fixture qw(read_rows error_matches);
use Math::BigInt;
use Math::RiceMath::Sequences
    qw(guess_linear_recurrence linear_recurrence_nth linear_recurrence_nth_mod);

my $path = File::Spec->catfile( $FindBin::Bin, 'fixtures', 'values.tsv' );

sub _list {
    my ($text) = @_;
    $text =~ s/[\[\]]//gxms;
    return length $text ? split /,/xms, $text : ();
}

my %call = (
    guess_linear_recurrence => sub {
        my ( $list, $out_len, $work_len ) = @_;
        my @out  = (0) x $out_len;
        my @work = (0) x $work_len;
        my $l    = guess_linear_recurrence( [ _list($list) ], \@out, \@work );
        return defined $l ? $l . ';[' . join( ',', @out[ 0 .. $l - 1 ] ) . ']' : 'none';
    },
    linear_recurrence_nth => sub {
        my ( $coeffs, $init, $n, $work_len ) = @_;
        return linear_recurrence_nth( [ _list($coeffs) ], [ _list($init) ], $n,
            [ (0) x $work_len ] );
    },
    linear_recurrence_nth_mod => sub {
        my ( $coeffs, $init, $n, $p, $work_len ) = @_;
        return linear_recurrence_nth_mod(
            [ _list($coeffs) ],
            [ _list($init) ],
            $n, $p, [ (0) x $work_len ]
        );
    },
);
my $replayed = 0;

# Given generated rows, when each port runs, then exact text and error classes match Rust.
for my $row ( @{ read_rows($path) } ) {
    my $code = $call{ $row->{function} } or next;
    $replayed++;
    my $got   = eval { $code->( split /;/xms, $row->{args} ) };
    my $err   = $@;
    my $label = "$row->{function}($row->{args})";
    $label = substr $label, 0, 60;
    if ( defined $row->{error} ) {
        ok( error_matches( $row->{error}, $err ), "$label error" ) or diag("$err");
        next;
    }
    is( $err, q{},       "$label succeeds" );
    is( $got, $row->{o}, "$label exact" );
}
is( $replayed, 49, 'replayed all three functions' );

# Given Rust edge inputs, when called, then the special cases agree.
my @out = (0) x 3;
is( guess_linear_recurrence( [], \@out, [ (0) x 2 ] ), 0, 'empty sequence gives length 0' );
is( guess_linear_recurrence( [ 1, 2, 3 ], \@out, [ (0) x 17 ] ), undef, 'too few terms give none' );
my $big   = Math::BigInt->new(2)->bpow(126);
my @terms = map { $big->copy->badd($_) } 0 .. 3;
ok( error_matches(
        'Overflow',
        dies { guess_linear_recurrence( \@terms, [ (0) x 4 ], [ (0) x 22 ] ) }
    ),
    'check overflow'
);
is( linear_recurrence_nth( [ 2, -1 ], [ 0, 1 ], 5, [ 0, 0 ] ), 5, 'arithmetic progression' );
ok( error_matches(
        'Overflow',
        dies { linear_recurrence_nth( [ 2, -1 ], [ $big, $big->copy->binc ], 2, [ 0, 0 ] ) }
    ),
    'partial product overflows although the term would fit'
);
is( linear_recurrence_nth_mod( [5],      [3],      0, 7, [ (0) x 4 ] ), 3, 'index zero' );
is( linear_recurrence_nth_mod( [ 1, 1 ], [ 0, 1 ], 5, 2, [ (0) x 8 ] ), 1, 'modulus 2' );

done_testing;

1;
