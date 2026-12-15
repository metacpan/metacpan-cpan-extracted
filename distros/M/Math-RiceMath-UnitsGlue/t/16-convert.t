package main;

use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$Bin/lib";
use Fixture                   qw(read_rows float_checks exact_checks code);
use Math::RiceMath::UnitsGlue qw(Dimension Error Rational Unit
    product power convert convert_exact format_base symbol_of find_unit find_prefix);
use Math::RiceMath::UnitsGlue::Lookup;

my $U = Unit();
my $R = Rational();
my $D = Dimension();

# The unit and prefix tables come from the lookup module (read from the generated Rust table).
my ( %unit, %prefix );
$unit{ $_->symbol } = $_->unit for @{ Math::RiceMath::UnitsGlue::Lookup::units() };
for my $p ( @{ Math::RiceMath::UnitsGlue::Lookup::prefixes() } ) {
    $prefix{ $p->symbol }
        = $U->new( $D->DIMENSIONLESS, $R->new( 10, 1 )->checked_powi( $p->exponent ), 0 );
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
        my $base = $unit{$sym};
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

sub rational_of { my ($t) = @_; return $R->new( split m{/}xms, $t ); }

sub fails {
    my ( $run, $code, $name ) = @_;
    my $ok  = eval { $run->(); 1 };
    my $err = $@;
    ok( !$ok, "$name throws" );
    is( ref($err) && $err->isa( Error() ) ? code($err) : "$err", $code, "$name error class" );
    return;
}

sub run_exact {
    my ($row) = @_;
    my ( $name, $args ) = ( $row->{function}, $row->{args} );
    if ( $name eq 'convert_exact' ) {
        my ( $v, $from, $to ) = split /,/xms, $args, 3;
        return convert_exact( rational_of($v), unit_of($from), unit_of($to) )->to_string;
    }
    if ( $name eq 'format_base' ) {
        my @e   = split /,/xms, $args;
        my $buf = "\0" x pop @e;
        return format_base( $D->new(@e), \$buf );
    }
    return symbol_of( unit_of($args) )   if $name eq 'symbol_of';
    return unit_text( find_unit($args) ) if $name eq 'find_unit';
    my $p = find_prefix($args);
    return join q{|}, $p->symbol, $p->name, $p->exponent;
}

my %mine  = map { $_ => 1 } qw(convert_exact format_base symbol_of find_unit find_prefix);
my $total = 0;

# Given an exact fixture row, when the function runs, then the text or the error code equals Rust.
for my $row ( grep { $mine{ $_->{function} } }
    @{ read_rows( File::Spec->catfile( $Bin, 'fixtures', 'exact.tsv' ) ) } )
{
    $total++;
    my $label = "$row->{function} $row->{args}";
    if ( defined $row->{error} ) {
        fails( sub { run_exact($row) }, $row->{error}, $label );
        next;
    }
    my $text = eval { run_exact($row) };
    ok( defined $text && exact_checks( $row, $text ), "exact $label" );
}

# Given a float row, when convert runs, then the value is within the Rust tolerance.
for my $file (qw(values.tsv values_f32.tsv)) {
    my $f32  = $file eq 'values_f32.tsv';
    my $rows = read_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) );
    for my $row ( grep { $_->{function} eq 'convert' } @{$rows} ) {
        $total++;
        my ( $from, $to ) = split /,/xms, $row->{units}, 2;
        my $label = "$file convert $row->{value} $row->{units}";
        my $run   = sub {
            convert( $row->{value}, unit_of($from), unit_of($to), $f32 ? 'f32' : 'f64' );
        };
        if ( defined $row->{error} ) { fails( $run, $row->{error}, $label ); next; }
        my $y = eval { $run->() };
        ok( defined $y && float_checks( $row, $y, $f32 ), $label );
    }
}

# Given edge inputs of the Rust unit tests, when the functions run, then the Rust results follow.
is( convert( 32, unit_of('degF'), unit_of('degC') ), 0, 'convert zero point' );
fails( sub { convert( 9**9**9, unit_of('m'), unit_of('ft') ) },
    'InvalidInput:value', 'convert inf' );
is( convert_exact( $R->ONE, $U->ONE, $U->ONE )->to_string, '1/1', 'convert_exact one' );
fails( sub { convert_exact( $R->ONE, unit_of('deg'), unit_of('rad') ) }, 'NoValue', 'exact pi' );
my $pressure = $D->PRESSURE;
my $buf      = "\0" x 32;
is( format_base( $pressure, \$buf ), 'kg*m^-1*s^-2', 'format_base pressure' );
is( substr( $buf, 0, 12 ),           'kg*m^-1*s^-2', 'format_base writes the buffer' );
is( symbol_of( find_unit('m') ),     'm',            'symbol_of metre' );
fails( sub { symbol_of( unit_of('k|m') ) }, 'InvalidInput:u', 'symbol_of no row' );
is( find_unit('km')->factor->to_string, '1000/1', 'find_unit km' );
fails( sub { find_unit('mkg') }, 'PrefixNotAllowed@0', 'find_unit mkg' );
is( find_prefix('k')->exponent, 3, 'find_prefix k' );
fails( sub { find_prefix(q{}) }, 'UnknownUnit@0', 'find_prefix empty' );

note("Replayed convert rows: $total");
ok( $total > 0, 'rows replayed' );
done_testing;
1;
