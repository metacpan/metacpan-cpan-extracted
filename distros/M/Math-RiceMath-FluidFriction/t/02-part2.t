package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::FluidFriction;

# The expected bits are the results of the Rust core. The gate runs the Rust
# example fixture_results once and gives its output in RICEMATH_FLUID_FRICTION_RESULTS:
# columns kind, precision, function, re bits, ed bits, status, value bits.
my $results = $ENV{RICEMATH_FLUID_FRICTION_RESULTS};
if ( !defined $results || !-f $results ) {
    skip_all('RICEMATH_FLUID_FRICTION_RESULTS is not set');
}

my $FULL = 'Math::RiceMath::FluidFriction';

# pack format, hex digits, per precision.
my %PREC = (
    f64 => { pack => 'd>', hex => 16, suffix => q{} },
    f32 => { pack => 'f>', hex => 8,  suffix => '_f32' },
);

my %rows;    # "prec/name" => [ { re, ed, status, value }, ... ]
open my $fh, '<', $results or croak "results: $!";
while ( my $line = <$fh> ) {
    chomp $line;
    my ( $kind, $prec, $name, $re, $ed, $status, $value ) = split /\t/xms, $line;
    next if !defined $value || $kind ne 'F' || $re eq q{-} || $ed eq q{-};
    push @{ $rows{"$prec/$name"} }, { re => $re, ed => $ed, status => $status, value => $value };
}
close $fh or croak "results: $!";

sub from_bits {
    my ( $prec, $bits ) = @_;
    return unpack $PREC{$prec}{pack}, pack 'H*', $bits;
}

sub to_bits {
    my ( $prec, $value ) = @_;
    return unpack 'H*', pack $PREC{$prec}{pack}, $value;
}

my %module = (
    colebrook          => [qw(colebrook)],
    explicit_1947_1973 => [qw(moody alshul_1952 wood_1966 churchill_1973 eck_1973)],
    explicit_1976_1980 => [qw(jain_1976 swamee_jain_1976 churchill_1977 chen_1979 round_1980)],
    explicit_1980_1983 =>
        [qw(shacham_1980 barr_1981 zigrang_sylvester_1 zigrang_sylvester_2 haaland)],
    explicit_1984_2002 => [qw(serghides_1 serghides_2 tsal_1989 manadilli_1997 romeo_2002)],
);

sub check_values {
    for my $mod ( sort keys %module ) {
        for my $name ( @{ $module{$mod} } ) {
            for my $prec ( sort keys %PREC ) {
                my $code = $FULL->can("$name$PREC{$prec}{suffix}");
                ok( $code, "$name$PREC{$prec}{suffix} exists" ) or next;
                my @ok = grep { $_->{status} == 0 } @{ $rows{"$prec/$name"} || [] };
                ok( @ok >= 2, "$name $prec has two valid inputs" ) or next;
                for my $row ( @ok[ 0, 1 ] ) {
                    my @input = map { from_bits( $prec, $row->{$_} ) } qw(re ed);
                    my $got   = $code->(@input);
                    is( to_bits( $prec, $got ), $row->{value},
                        "$name $prec $row->{re} $row->{ed}" );
                }
            }
        }
    }
    return;
}

# One error case per module: the class and the fields of the status.
my %class = (
    1 => "${FULL}::Error::InvalidInput",
    2 => "${FULL}::Error::NoValue",
);

sub check_errors {
    for my $mod ( sort keys %module ) {
        my $name = $module{$mod}[0];
        my ($bad) = grep { $_->{status} != 0 } @{ $rows{"f64/$name"} || [] };
        ok( $bad, "$mod: $name has an error row" ) or next;
        my $status = $bad->{status};
        my $kind   = $status & 0xFF;
        my @input  = map { from_bits( 'f64', $bad->{$_} ) } qw(re ed);
        my $err    = dies { $FULL->can($name)->(@input) };
        isa_ok( $err, [ $class{$kind} ], "$mod: $name error class" );
        is( $err->status,   $status,              "$mod: status" );
        is( $err->kind,     $kind,                "$mod: kind" );
        is( $err->position, ( $status >> 8 ) - 1, "$mod: position" );
        like( "$err", qr/status\s\Q$status\E/xms, "$mod: message" );
    }
    return;
}

check_values();
check_errors();

# Every exported name has POD.
open my $pm, '<', $INC{'Math/RiceMath/FluidFriction.pm'} or croak "pm: $!";
my $text = do { local $/ = undef; <$pm> };
close $pm or croak "pm: $!";
for my $export (@Math::RiceMath::FluidFriction::EXPORT_OK) {
    ok( $text =~ m{^=head2\s+\Q$export\E\(|C<\Q$export\E>}xms, "$export has POD" );
}

done_testing;

1;
