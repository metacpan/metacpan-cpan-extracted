package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$Bin/lib";
use Fixture                   qw(read_rows float_checks exact_checks);
use Math::RiceMath::UnitsGlue qw(Dimension Error Rational Unit Conversion UnitDef Prefix
    Argument Kind Role);

my $U   = Unit();
my $R   = Rational();
my $D   = Dimension();
my $E   = Error();
my $one = $R->ONE;

sub fails {
    my ( $run, $kind, $name ) = @_;
    my $ok  = eval { $run->(); 1 };
    my $err = $@;
    ok( !$ok, "throws $kind" );
    isa_ok( $err, [ "${E}::$kind", $E ] );
    is( $err->name, $name, 'argument name' ) if defined $name;
    return;
}

# Given the Rust unit tests, when ported, then the same values and errors result.
my $inch = $U->new( $D->LENGTH, $R->new( 127, 5000 ), 0 );
is( $inch->value, 0.0254, 'inch value to the bit' );
fails( sub { $U->new( $D->LENGTH, $R->ZERO, 0 ) }, 'InvalidInput', 'factor' );
fails( sub { $U->new( $D->LENGTH, $one, 5 ) }, 'NoValue' );
my $u = $U->ONE;
ok( !$u->is_affine && $u->pi == 0 && $u->offset->is_zero, 'ONE is linear' );
my @one_fields = ( $u->factor->to_string, $u->dimension, $u->value );
is( \@one_fields, [ '1/1', $D->DIMENSIONLESS, 1.0 ], 'ONE factor, dimension and value' );
my $affine = $U->from_parts( $D->TIME, $one, 0, $R->new( 1, 2 ), 1.0 );
is( $affine->is_affine, 1, 'affine unit' );

my $c = Conversion()->new( $one, 1, $R->ZERO );
is( [ $c->ratio->to_string, $c->pi, $c->zero->to_string ], [ '1/1', 1, '0/1' ], 'Conversion' );

my $factor_value = \&Math::RiceMath::UnitsGlue::Unit::factor_value;
my $scaled_value = \&Math::RiceMath::UnitsGlue::Unit::scaled_value;
my $pi_power     = \&Math::RiceMath::UnitsGlue::Unit::pi_power;
my $unit_one     = $R->new( 1, 1 )->checked_powi(0);
is( $factor_value->( $one, 1, 'f64' ), 3.141592653589793, 'pi as f64' );
fails( sub { $factor_value->( $one, -5, 'f32' ) }, 'NoValue' );
is( $scaled_value->( $one, -8, 'f32' ) > 0, 1, 'pi^-8 in f32' );
fails( sub { $scaled_value->( $one,      9, 'f32' ) }, 'NoValue' );
fails( sub { $scaled_value->( $unit_one, 9, 'f64' ) }, 'NoValue' );

# Given the generated pi powers, when computed, then every bit equals the Rust table.
open my $fh, '<',
    File::Spec->catfile( $Bin, '..', 'lib', 'Math', 'RiceMath', 'UnitsGlue', 'data', 'units.rs' )
    or croak "units.rs: $!";
my $text = do { local $/ = undef; <$fh> };
close $fh or croak "close: $!";
for my $case ( [ f64 => 'PI_POWERS_F64' ], [ f32 => 'PI_POWERS_F32' ] ) {
    my ( $type, $name ) = @{$case};
    my ($body) = $text =~ m/$name:[^=]*=\s*\[(.*?)\];/xms;
    my @bits = $body =~ m/from_bits\(0x([0-9a-f_]+)\)/xmsg;
    is( scalar @bits, 17, "$name rows" );
    for my $k ( -8 .. 8 ) {
        my $hex = $bits[ $k + 8 ];
        $hex =~ tr/_//d;
        my $want
            = $type eq 'f64'
            ? unpack( 'd>', pack( 'H16', $hex ) )
            : unpack( 'f>', pack( 'H8',  $hex ) );
        is( $pi_power->( $k, $type ), $want, "$type pi^$k" );
    }
}
is( $pi_power->( 9, 'f64' ), undef, 'pi^9 is out of range' );

# Given the table row classes, when built, then the fields read back.
my $kind = Kind()->new('SiBase');
is( $kind->name, 'SiBase', 'kind' );
ok( dies { Kind()->new('Nope') }, 'unknown kind' );
is( Role()->Input->name,  'Input',  'role input' );
is( Role()->Output->name, 'Output', 'role output' );
ok( dies { Role()->new('X') }, 'unknown role' );
my %def_fields = ( symbol => 'in', name => 'inch', kind => $kind, prefixable => 0, unit => $inch );
my $def        = UnitDef()->new(%def_fields);
is( [ $def->symbol, $def->name, $def->prefixable ], [ 'in', 'inch', 0 ], 'UnitDef' );
is( $def->unit,                                     $inch,               'UnitDef unit' );
my $pre = Prefix()->new( symbol => 'k', name => 'kilo', exponent => 3 );
is( [ $pre->symbol, $pre->name, $pre->exponent ], [ 'k', 'kilo', 3 ], 'Prefix' );
my $arg = Argument()->new(
    krate      => 'c',
    function   => 'f',
    variant    => 'si',
    role       => Role()->Input,
    name       => 'n',
    stated     => 'ft3',
    expression => 'ft^3',
    unit       => $inch
);
my @arg_fields = ( $arg->krate, $arg->function, $arg->stated, $arg->expression );
is( \@arg_fields, [ 'c', 'f', 'ft3', 'ft^3' ], 'Argument' );

# Given the fixture files, when scanned, then no row belongs to these types (0 functions).
my $total = 0;
for my $file (qw(exact.tsv values.tsv values_f32.tsv)) {
    my $rows = read_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) );
    ok( @{$rows} > 0, "$file decoded" );
    my @mine = grep { $_->{function} =~ m/\A(?:unit|table)\z/xms } @{$rows};
    is( scalar @mine, 0, "$file has no unit or table function rows" );
    $total += @mine;
    for my $row ( @{$rows} ) {
        next if defined $row->{error};
        if ( exists $row->{o} ) {
            ok( float_checks( $row, $row->{o}, $file eq 'values_f32.tsv' ), 'oracle within bound' );
        }
        else { ok( exact_checks( $row, $row->{value} ), 'exact oracle text' ); }
    }
}
note("Replayed unit and table rows: $total (0 generated functions)");
done_testing;

1;
