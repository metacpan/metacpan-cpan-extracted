package main;
use strict;
use warnings;
use Test2::V0;
use FindBin    ();
use File::Spec ();
use lib "$FindBin::Bin/lib";
use Fixture ();
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Error;

my $P    = 'Math::RiceMath::Padic::Padic';
my $MAXV = Math::RiceMath::Padic::Padic::MAX_VALUATION();

# The fixture file has no row of src/padic.rs: the reader gives every other row.
my $rows = Fixture::read_rows( File::Spec->catfile( $FindBin::Bin, 'fixtures', 'exact.tsv' ) );
is( scalar @{$rows}, 4315, 'the reader gives 4315 rows of exact.tsv' );
my @own = grep { $_->{function} =~ m{\A(?:new|zero|normalized)\z}msx } @{$rows};
is( scalar @own, 0, 'padic.rs has 0 fixture rows to replay' );

sub name_of {
    my ($code) = @_;
    my $x = eval { $code->(); 1 };
    return 'ok' if $x;
    return ref $@ && $@->kind eq 'InvalidInput' ? $@->name : 'other';
}

subtest 'new checks in order' => sub {
    is( name_of( sub { $P->new( 4, 0,         1,  1 ) } ),  'p',    'p' );
    is( name_of( sub { $P->new( 4, $MAXV + 1, 0,  9 ) } ),  'p',    'p first' );
    is( name_of( sub { $P->new( 5, $MAXV + 1, 1,  1 ) } ),  'val',  'val' );
    is( name_of( sub { $P->new( 5, -$MAXV,    1,  1 ) } ),  'ok',   'edge val' );
    is( name_of( sub { $P->new( 5, 0,         0,  1 ) } ),  'prec', 'zero with prec' );
    is( name_of( sub { $P->new( 5, 0,         1,  0 ) } ),  'prec', 'prec 0' );
    is( name_of( sub { $P->new( 2, 0,         1,  63 ) } ), 'prec', 'too large' );
    is( name_of( sub { $P->new( 2, 0,         1,  62 ) } ), 'ok',   '2^62' );
    is( name_of( sub { $P->new( 5, 0,         25, 2 ) } ),  'unit', 'unit too big' );
    is( name_of( sub { $P->new( 5, 0,         10, 3 ) } ),  'unit', 'p divides' );
    is( name_of( sub { $P->zero( 5, $MAXV + 1 ) } ), 'absolute_precision',   'zero val' );
    is( name_of( sub { $P->zero( 6, 1 ) } ),         'p',                    'zero p' );
    is( name_of( sub { $P->new( 18446744073709551557, 0, 1, 1 ) } ), 'prec', 'big prime' );
};

subtest 'accessors and normal form' => sub {
    my $x = $P->new( 7, -2, 48, 2 );
    is( [ $x->prime, $x->valuation, $x->unit, $x->precision ], [ 7, -2, 48, 2 ], 'fields' );
    is( $x->absolute_precision,                                0, 'absolute precision' );
    ok( !$x->is_zero, 'not zero' );
    my $z = $P->zero( 7, -3 );
    ok( $z->is_zero && $z->absolute_precision == -3, 'zero' );
    is( $P->normalized( 5, 1, 75,  4 ), $P->new( 5, 3, 3, 2 ), 'factors move' );
    is( $P->normalized( 5, 1, 625, 4 ), $P->zero( 5, 5 ),      'zero residue' );
    is( $P->normalized( 5, 1, 626, 4 ), $P->new( 5, 1, 1, 4 ), 'wraps' );
    my $e = dies { $P->normalized( 5, $MAXV, 5, 4 ) };
    is( $e->kind, 'NoValue', 'valuation out of range' );
    $e = dies { $P->normalized( 2, 0, 1, 63 ) };
    is( $e->kind, 'NoValue', 'modulus too large' );
};

subtest 'errors' => sub {
    my $e = dies { $P->new( 6, 0, 1, 1 ) };
    isa_ok( $e, ['Math::RiceMath::Padic::Error::InvalidInput'] );
    is( "$e", 'invalid input p: must be a prime', 'Display text' );
    ok( Fixture::error_ok( 'InvalidInput:p', $e ), 'error_ok name' );
    $e = dies { $P->normalized( 2, 0, 1, 63 ) };
    is( "$e", 'no value: p^prec is above 2^62', 'NoValue text' );
    ok( Fixture::error_ok( 'NoValue', $e ), 'error_ok NoValue' );
};

done_testing;

1;
