package main;
use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use FindBin    ();
use File::Spec ();
use lib "$FindBin::Bin/lib";
use Fixture                      ();
use Math::RiceMath::Padic::Roots qw(sqrt is_square teichmuller hilbert_symbol
    square_class form_discriminant hasse_invariant is_isotropic);
my $P         = 'Math::RiceMath::Padic::Padic';
my @functions = qw(sqrt is_square teichmuller hilbert_symbol square_class
    form_discriminant hasse_invariant is_isotropic);
my %count;

sub value {
    my ( $p, $text ) = @_;
    my ( $v, $u, $r, $q ) = split /[:@]/msx, $text;
    return $P->new( $q // $p, $v, $u, $r );
}

sub execute {
    my ( $f, $p, $args ) = @_;
    my @a = Fixture::fields($args);
    if ( $f eq 'teichmuller' ) { return teichmuller( $p, @a ) }
    my @x = map { value( $p, $_ ) } @a;
    return Math::RiceMath::Padic::Roots->can($f)
        ->( $f =~ m{\A(?:form_discriminant|hasse_invariant|is_isotropic)\z}msx ? \@x : @x );
}

sub check_row {
    my ( $f, $p, $args, $error, $want ) = @_;
    $count{$f}++;
    my $got = eval { execute( $f, $p, $args ) };
    my $err = $@;
    if ( defined $error ) {
        ok( Fixture::error_ok( $error, $err ), "$f: $args error $error" );
    }
    else {
        is( $err, q{}, "$f: $args success" );
        $got = join q{:}, $got->valuation, $got->unit, $got->precision
            if $f eq 'sqrt' || $f eq 'teichmuller';
        $want = $want eq 'true' ? 1 : 0 if $want eq 'true' || $want eq 'false';
        is( "$got", "$want", "$f: exact result" );
    }
    return;
}
for my $file (qw(exact hilbert)) {
    for my $r (
        @{ Fixture::read_rows( File::Spec->catfile( $FindBin::Bin, 'fixtures', "$file.tsv" ) ) } )
    {
        next if !grep { $_ eq $r->{function} } @functions;
        check_row( @{$r}{qw(function p args error o)} );
    }
}
open my $fh, '<', File::Spec->catfile( $FindBin::Bin, 'fixtures', 'quadratic_form.tsv' )
    or croak "$!";
while ( my $line = <$fh> ) {
    next if $line =~ m{\A\#}msx;
    chomp $line;
    my ( $f, $p, $args, $err, $want ) = split /\t/msx, $line;
    check_row( $f, $p, $args, $err eq q{-} ? undef : $err, $want );
}
close $fh or croak "$!";
my @counts = ( 206, 206, 138, 238, 122, 23, 23, 23 );
for my $i ( 0 .. $#functions ) {
    is( $count{ $functions[$i] }, $counts[$i], "$functions[$i]: all rows replayed" );
}
subtest 'Rust edge inputs and identities' => sub {
    for my $a ( -5 .. 5 ) {
        use integer;
        my $z = $P->zero( 3, $a );
        is( sqrt($z)->valuation, $a / 2 + ( $a > 0 && $a % 2 ? 1 : 0 ), 'zero ceiling' );
        is( is_square($z),       1,                                     'zero is square' );
    }
    my $low = $P->new( 2, 0, 1, 2 );
    is( dies { sqrt($low) }->kind,      'NoValue', 'sqrt low binary precision' );
    is( dies { is_square($low) }->kind, 'NoValue', 'square low binary precision' );
    for my $p ( 5, 7, 13 ) {
        for my $a ( 1 .. $p - 1 ) {
            my $t = teichmuller( $p, $a, 6 );
            is( $t->unit % $p, $a, 'Teichmuller residue' );
            is( Math::BigInt->new( $t->unit )->bmodpow( $p - 1, $p**6 )->bstr,
                '1', 'root of unity' );
        }
    }
    my $x   = $P->new( 3, 1, 2, 1 );
    my $neg = Math::RiceMath::Padic::Arith::neg($x);
    is( hilbert_symbol( $x, $neg ), 1, 'symbol of a and -a' );
    is( square_class($x),           6, 'odd valuation nonsquare class' );
    for my $v ( -( 1 << 30 ), 1 << 30 ) {
        my $a = $P->new( 3, $v, 1, 1 );
        is( dies { form_discriminant( [ $a, $a ] ) }->kind, 'NoValue', 'determinant overflow' );
    }
    is( hasse_invariant( [$x] ),      1, 'one dimensional Hasse invariant' );
    is( is_isotropic( [ $x, $neg ] ), 1, 'hyperbolic plane' );
    is( is_isotropic( [ ($x) x 5 ] ), 1, 'dimension five' );
};
done_testing;

1;
