package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$Bin/lib";
use Fixture                   qw(read_rows float_checks exact_checks code);
use Math::RiceMath::UnitsGlue qw(Dimension Error Rational Unit Conversion
    product quotient power root factor_value conversion);

my $U = Unit();
my $R = Rational();
my $D = Dimension();

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close: $!";
    return $text;
}

# The unit and prefix tables are read from the generated Rust table (no value is typed here).
my $table = slurp(
    File::Spec->catfile( $Bin, '..', 'lib', 'Math', 'RiceMath', 'UnitsGlue', 'data', 'units.rs' ) );
my ( %unit, %prefix );
my $raw_re  = qr{Rational::raw\(([-\d_]+),\s([\d_]+)\)}xms;
my $head_re = qr{symbol:\s"([^"]+)".*?Dimension::new\(([^)]*)\),\s}xms;
my $tail_re = qr{\s(-?\d+),\s}xms;
my $bits_re = qr{f64::from_bits\(0x([0-9a-f_]+)\)}xms;
my $row_re  = qr{$head_re$raw_re,$tail_re$raw_re,\s$bits_re}xms;

for my $line ( split /\n/xms, $table ) {
    if ( my ( $sym, $dims, $n, $d, $pi, $on, $od, $hex ) = $line =~ $row_re ) {
        tr/_//d for $hex, $n, $d, $on, $od;
        my @e = split /,\s*/xms, $dims;
        $unit{$sym} = $U->from_parts(
            $D->new(@e), $R->new( $n, $d ),
            $pi,
            $R->new( $on, $od ),
            unpack( 'd>', pack( 'H16', $hex ) )
        );
    }
    elsif ( $line =~ m/Prefix\s\{\ssymbol:\s"([^"]+)",.*exponent:\s(-?\d+)/xms ) {
        $prefix{$1} = $U->new( $D->DIMENSIONLESS, $R->new( 10, 1 )->checked_powi($2), 0 );
    }
}

# The decoder of the spec layout of PLAN.md (item [prefix|]symbol[^int], joined by one space).
sub unit_of {
    my ($spec) = @_;
    return $U->ONE      if $spec eq '1';
    return $unit{$spec} if exists $unit{$spec};
    my $out = $U->ONE;
    for my $item ( split /[ ]/xms, $spec ) {
        my ( $pre, $rest ) = $item =~ m/\A(?:([^|]*)\|)?(.*)\z/xms;
        my ( $sym, $k ) = split /\^/xms, $rest;
        my $base = $unit{$sym} // croak "not a table symbol: $sym";
        $base = product( $prefix{$pre}, $base ) if defined $pre;
        $out  = product( $out,          power( $base, $k // 1 ) );
    }
    return $out;
}

sub unit_text {
    my ($u) = @_;
    return join q{;}, join( q{,}, @{ $u->dimension->{exponents} } ), $u->factor->to_string,
        $u->pi, $u->offset->to_string;
}

sub conversion_text {
    my ($c) = @_;
    return join q{;}, $c->ratio->to_string, $c->pi, $c->zero->to_string;
}

sub fails {
    my ( $run, $code, $name ) = @_;
    my $ok  = eval { $run->(); 1 };
    my $err = $@;
    ok( !$ok, "$name throws" );
    is( ref($err) && $err->isa( Error() ) ? code($err) : "$err", $code, "$name error class" );
    return;
}

# Runs one exact row; returns the text of the result.
sub run_exact {
    my ($row) = @_;
    my ( $name, $args ) = ( $row->{function}, $row->{args} );
    my ( $x, $y ) = split /,/xms, $args, 2;
    return unit_text( product( unit_of($x), unit_of($y) ) )  if $name eq 'product';
    return unit_text( quotient( unit_of($x), unit_of($y) ) ) if $name eq 'quotient';
    return unit_text( power( unit_of($x), $y ) )             if $name eq 'power';
    return unit_text( root( unit_of($x), $y ) )              if $name eq 'root';
    return conversion_text( conversion( unit_of($x), unit_of($y) ) );
}

my %mine  = map { $_ => 1 } qw(product quotient power root factor_value conversion);
my $total = 0;

# Given an exact fixture row, when the function runs, then the text or the error code equals Rust.
my $exact = read_rows( File::Spec->catfile( $Bin, 'fixtures', 'exact.tsv' ) );
for my $row ( grep { $mine{ $_->{function} } } @{$exact} ) {
    $total++;
    my $label = "$row->{function} $row->{args}";
    if ( defined $row->{error} ) {
        fails( sub { run_exact($row) }, $row->{error}, $label );
        next;
    }
    my $text = eval { run_exact($row) };
    ok( defined $text && exact_checks( $row, $text ), "exact $label" );
}

# Given a float row, when factor_value runs, then the value is within the Rust tolerance.
for my $file (qw(values.tsv values_f32.tsv)) {
    my $f32  = $file eq 'values_f32.tsv';
    my $rows = read_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) );
    for my $row ( grep { $mine{ $_->{function} } } @{$rows} ) {
        $total++;
        my $label = "$file factor_value $row->{units}";
        my $run   = sub { factor_value( unit_of( $row->{units} ), $f32 ? 'f32' : 'f64' ) };
        if ( defined $row->{error} ) { fails( $run, $row->{error}, $label ); next; }
        my $y = eval { $run->() };
        ok( defined $y && float_checks( $row, $y, $f32 ), $label );
    }
}

# Given edge inputs of the Rust unit tests, when the functions run, then the Rust results follow.
is( unit_text( product( unit_of('N'), unit_of('m') ) ), unit_text( unit_of('J') ), 'product N m' );
fails( sub { product( unit_of('degC'), unit_of('m') ) }, 'InvalidInput:a', 'product affine' );
is( unit_text( quotient( unit_of('m'), unit_of('m') ) ), unit_text( $U->ONE ), 'quotient m/m' );
is( unit_text( power( unit_of('ft'), 0 ) ),              unit_text( $U->ONE ), 'power k = 0' );
fails( sub { power( unit_of('degC'), 0 ) }, 'InvalidInput:u', 'power affine k = 0' );
my $ft = unit_of('ft');
is( unit_text( root( power( $ft, 2 ), 2 ) ), unit_text($ft), 'root of a square' );
fails( sub { root( unit_of('gal'), 3 ) }, 'InvalidInput:u', 'root not exact' );
is( factor_value( unit_of('in') ), 0.0254, 'factor_value inch' );
fails( sub { factor_value( power( unit_of('y|m'), 2 ), 'f32' ) },
    'NoValue', 'factor_value f32 tiny' );
my $map = conversion( unit_of('degF'), unit_of('degC') );
is( [ $map->ratio->to_string, $map->zero->to_string ], [ '5/9', '32/1' ], 'conversion degF degC' );
fails( sub { conversion( unit_of('m'), unit_of('s') ) }, 'DimensionMismatch', 'conversion dims' );

note("Replayed algebra rows: $total");
ok( $total > 0, 'rows replayed' );
done_testing;

1;
