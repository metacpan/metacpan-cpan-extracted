package main;
use strict;
use warnings;

BEGIN {
    if ( eval { require Test2::V0; 1; } ) {
        Test2::V0->import;
    }
    else { require Test::More; Test::More::plan( skip_all => 'Test2::V0 is not installed' ); }
}
use Carp qw(croak);
use File::Spec;
use FindBin qw($RealBin);
use lib "$RealBin/lib";
use Fixture;
use Math::RiceMath::GraphInvariants;
my $G      = 'Math::RiceMath::GraphInvariants::Graph';
my $P      = 'Math::RiceMath::GraphInvariants::IntPoly';
my $T      = 'Math::RiceMath::GraphInvariants::TuttePoly';
my @names  = @Math::RiceMath::GraphInvariants::EXPORT_OK[ 0 .. 6 ];
my %wanted = map  { $_ => 1 } @names;
my @rows   = grep { $wanted{ $_->{function} } } @{ Fixture::read_table('exact.tsv') };

sub additional_rows {
    my ($file) = @_;
    my @extra;
    open my $fh, '<', File::Spec->catfile( $RealBin, 'fixtures', $file ) or croak "open: $!";
    my @lines = <$fh>;
    close $fh or croak "close: $!";
    for my $line (@lines) {
        next if $line =~ /\A\#/xms;
        chomp $line;
        my %row;
        @row{qw(function case graph ints error o x)} = split /\t/xms, $line;
        $row{$_} = undef for grep { $row{$_} eq q{-} } keys %row;
        $row{$_} =~ tr/,/;/ for grep { defined $row{$_} } qw(o x);
        push @extra, \%row;
    }
    return @extra;
}

push @rows, additional_rows($_) for qw(charpoly_more.tsv charpoly_seidel.tsv);

# Given each independent row, when its function runs, then exact O/X values or errors agree.
for my $row (@rows) {
    my $fn = Math::RiceMath::GraphInvariants->can( $row->{function} );
    my ( $got, $err );
    eval {
        $got = $fn->(
            Fixture::graph( $row->{graph} =~ s/:-\z/:/rxms ),
            defined $row->{ints} ? $row->{ints} : ()
        );
        1;
    } or $err = $@;
    my $label = "$row->{function} $row->{case}";
    if ( defined $row->{error} ) { ok( Fixture::error_ok( $row->{error}, $err ), $label ); next; }
    ok( !$err, "$label succeeds" ) or next;
    my $values = ref $got && $got->isa($P) ? $got->coefficients : [$got];
    my $text   = [ map {"$_"} @{$values} ];
    is( $text, Fixture::exact( $row->{o} ), "$label O" );
    is( $text, Fixture::exact( $row->{x} ), "$label X" ) if defined $row->{x};
}
is( scalar @rows, 239, 'all 239 relevant fixture rows replayed' );

# Given empty input, when each polynomial runs, then its result is the constant one.
for my $name ( @names[ 0 .. 4 ] ) {
    my $fn = Math::RiceMath::GraphInvariants->can($name);
    is( $fn->( $G->empty(0) )->coefficients, [1], "$name empty" );
}
for my $name ( @names[ 5 .. 6 ] ) {
    my $fn = Math::RiceMath::GraphInvariants->can($name);
    is( "" . $fn->( $G->path(2), 128 ), '2', "$name length 128" );
}

# Given result types, when evaluated, then Rust unit-test values and errors agree.
sub error_is {
    my ( $kind, $code, $label ) = @_;
    return ok( Fixture::error_ok( $kind, dies { $code->() } ), $label );
}
my $p = $P->from_coefficients( [ 0, -2, 3, -1 ] );
is( [ $p->degree, $p->coefficient(40), "" . $p->evaluate(3) ], [ 3, 0, '-6' ], 'IntPoly' );
is( $P->new->coefficients,                                     [0],            'zero polynomial' );
is( $P->from_coefficients( [ 1, 0, 0 ] )->degree,              0,              'trailing zeros' );
error_is( 'InvalidInput:c', sub { $P->from_coefficients( [ (1) x 34 ] ) }, 'too long' );
error_is(
    'NoValue',
    sub { $P->from_coefficients( [ (0) x 32, 1 ] )->evaluate(16) },
    'Horner overflow'
);
my $t = $T->from_coefficients( 2, 1, [ 0, 1, 1, 0, 1, 0 ] );
is( [ $t->x_degree, $t->y_degree, "" . $t->evaluate( 2, 2 ), $t->coefficient( 30, 0 ) ],
    [ 2, 1, '8', 0 ], 'TuttePoly' );
error_is( 'InvalidInput:c', sub { $T->from_coefficients( 1, 1, [1] ) }, 'Tutte dimensions' );
my $max = Math::BigInt->new(2)->bpow(127)->bdec;
error_is( 'NoValue', sub { $t->evaluate( $max, 2 ) }, 'Tutte overflow' );
$t->add( 0, 0, '18446744073709551615' );
error_is( 'NoValue', sub { $t->add( 0, 0, 1 ) }, 'u64 overflow' );
done_testing();
1;
