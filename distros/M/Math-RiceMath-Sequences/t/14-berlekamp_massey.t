package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Fixture qw(read_rows error_matches);
use Math::BigInt;
use Math::RiceMath::Sequences qw(berlekamp_massey binomial catalan bell stirling2 stirling1);

my $path = File::Spec->catfile( $FindBin::Bin, 'fixtures', 'values.tsv' );
my %call = (
    binomial         => \&binomial,
    catalan          => \&catalan,
    bell             => \&bell,
    stirling2        => \&stirling2,
    stirling1        => \&stirling1,
    berlekamp_massey => sub {
        my ( $list, $p, $out_len, $work_len ) = @_;
        $list =~ s/[\[\]]//gxms;
        my @seq  = length $list ? split /,/xms, $list : ();
        my @out  = (0) x $out_len;
        my @work = (0) x $work_len;
        my $l    = berlekamp_massey( \@seq, $p, \@out, \@work );
        return $l . ';[' . join( ',', @out[ 0 .. $l - 1 ] ) . ']';
    },
);
my $replayed = 0;

# Given generated rows, when each port runs, then exact text and error variants match Rust.
for my $row ( @{ read_rows($path) } ) {
    my $code = $call{ $row->{function} } or next;
    $replayed++;
    my $got   = eval { $code->( split /;/xms, $row->{args} ) };
    my $err   = $@;
    my $label = "$row->{function}($row->{args})";
    if ( defined $row->{error} ) {
        ok( error_matches( $row->{error}, $err ), "$label error" ) or diag("$err");
        next;
    }
    is( $err, q{},       "$label succeeds" );
    is( $got, $row->{o}, "$label exact" );
    is( $got, $row->{x}, "$label route X" ) if defined $row->{x};

}
is( $replayed, 542, 'replayed all six functions' );

# Given Rust edge inputs, when called, then special cases and validation order agree.
is( binomial( 0, 1 ),            '0', 'binomial k above n' );
is( catalan(0),                  '1', 'Catalan empty case' );
is( bell(0),                     '1', 'Bell empty case' );
is( stirling2( 65_535, 1 ),      '1', 'second-kind narrow band' );
is( stirling1( 65_535, 65_535 ), '1', 'first-kind diagonal' );
for my $code ( \&stirling1, \&stirling2 ) {
    ok( error_matches( 'InvalidInput:n', dies { $code->( 65_536, 0 ) } ), 'domain before zero' );
}
for my $case (
    [ [ 2, 0 ], 4, 0, 0, 'p' ],
    [ [ 2, 0 ], 2, 0, 0, 'seq' ],
    [ [ 1, 0 ], 2, 1, 0, 'out' ],
    [ [ 1, 0 ], 2, 2, 5, 'work' ],
    [ [], 2, 0, 1, 'work' ]
    )
{
    my ( $seq, $p, $ol, $wl, $name ) = @{$case};
    my @out  = (123) x $ol;
    my @work = (123) x $wl;
    ok( error_matches( "InvalidInput:$name", dies { berlekamp_massey( $seq, $p, \@out, \@work ) } ),
        "first invalid $name"
    );
    is( \@out,  [ (123) x $ol ], 'invalid input preserves output' );
    is( \@work, [ (123) x $wl ], 'invalid input preserves scratch' );
}
my $p     = Math::BigInt->new(2)->bpow(64)->bsub(59);
my $minus = $p->copy->bdec->bstr;
my @out   = (0) x 4;
my @work  = (0) x 10;
is( berlekamp_massey( [ $minus, 1, $minus, 1 ], $p->bstr, \@out, \@work ),
    1, 'large-prime recurrence length' );
is( $out[0], $minus, 'large-prime negative coefficient is exact' );
is( berlekamp_massey( [ 0, 0, 1 ], 2, \@out, \@work ), 3, 'late nonzero term' );
is( berlekamp_massey( [],          2, \@out, \@work ), 0, 'empty sequence' );

done_testing;

1;
