package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use Encode     ();
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::ChemProps ();

# Given generated inputs, when Perl calls C, then compare with one run of the Rust
# core through fixture_results. No expected property value is typed here.
my $results = $ENV{RICEMATH_CHEM_PROPS_RESULTS};
skip_all('RICEMATH_CHEM_PROPS_RESULTS is not set') if !$results;
my @GROUPS = (
    [ lydersen => 'lydersen_tc lydersen_pc lydersen_vc' ],
    [   nasa => 'nasa7_cp_r nasa7_h_rt nasa7_s_r nasa9_cp_r nasa9_h_rt nasa9_s_r '
            . 'shomate_cp shomate_enthalpy shomate_entropy'
    ],
    [   transport => 'letsou_stiel_viscosity chapman_enskog_viscosity '
            . 'sato_riedel_conductivity eucken_conductivity eucken_modified_conductivity'
    ],
    [ vapor => 'antoine_pressure antoine_temperature wagner_pressure wagner36_pressure' ],
    [   vapor_cs =>
            'lee_kesler_pressure ambrose_walton_pressure acentric_factor lee_kesler_acentric'
    ],
    [ vaporization => 'watson_enthalpy pitzer_enthalpy riedel_enthalpy chen_enthalpy' ],
    [ loader       => 'parse_record record_eval' ],
);

sub module_rows {
    my ($group) = @_;
    my ( $module, $names ) = @{$group};
    return map { [ $_, $module ] } split q{ }, $names;
}

my @FUNCTIONS = map { module_rows($_) } @GROUPS;
my ( %bits, %errors, %seen );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close: $!";
    return $text;
}

sub decode_bits {
    my ($hex) = @_;
    return map { unpack 'd>', pack 'H16', $_ } split /,/msx, $hex;
}

sub record_from {
    my (@flat) = @_;
    my $r = Math::RiceMath::ChemProps::FFI::Record->new;
    for my $field (qw(present form count tmin tmax)) { $r->$field( shift @flat ) }
    $r->coefficients( \@flat );
    return $r;
}

sub arguments {
    my ( $name, @flat ) = @_;
    return Encode::decode( 'UTF-8', pack 'C*', @flat )   if $name eq 'parse_record';
    return ( record_from( splice @flat, 0, 13 ), @flat ) if $name eq 'record_eval';
    my @args;
    for my $spec ( @{ $Math::RiceMath::ChemProps::SPEC{$name} } ) {
        push @args, $spec =~ /:(\d+)\z/msx ? [ splice @flat, 0, $1 ] : shift @flat;
    }
    return @args;
}

sub output_bits {
    my ( $name, $type, $value ) = @_;
    my @values
        = $name eq 'parse_record'
        ? ( ( map { $value->$_ } qw(present form count tmin tmax) ), @{ $value->coefficients } )
        : ($value);

    # f32 comparisons pass through pack 'f', while numeric record fields stay double.
    return join q{,}, map { unpack 'H16', pack 'd>', $_ }
        map { $type eq 'f32' && $name ne 'parse_record' ? unpack 'f', pack 'f', $_ : $_ } @values;
}

# Independently call the C entry to check all fields of its caller-owned detail.
sub c_detail {
    my ( $name, $type, @args ) = @_;
    my $real = $type eq 'f32' ? 'float' : 'double';
    my $rec  = 'record(Math::RiceMath::ChemProps::FFI::Record)*';
    my @types
        = map { /:\d+\z/msx ? "$real\[]" : $real } @{ $Math::RiceMath::ChemProps::SPEC{$name} };
    if ( $name eq 'parse_record' ) {
        @types = ( 'string', 'size_t' );
        my $bytes = Encode::encode( 'UTF-8', $args[0] );
        @args = ( $bytes, length $bytes );
    }
    $types[0] = $rec if $name eq 'record_eval';
    my $is_parse = $name eq 'parse_record';
    my $out      = $is_parse ? Math::RiceMath::ChemProps::FFI::Record->new : 0;
    my $detail   = Math::RiceMath::ChemProps::FFI::Detail->new;
    my $ffi
        = FFI::Platypus->new( api => 2, lib => [ Math::RiceMath::ChemProps::FFI::library_path() ] );
    my $suffix = $type eq 'f32' ? '_f32' : q{};
    my $f      = $ffi->function(
        "rm_chemprops_$name$suffix" => [
            @types, $is_parse ? $rec : "$real*",
            'record(Math::RiceMath::ChemProps::FFI::Detail)*'
        ] => 'sint32'
    );
    $f->call( @args, $is_parse ? $out : \$out, $detail );
    return $detail;
}

sub check_row {
    my ($line) = @_;
    my ( $tag, $type, $number, $case, $args, $expected, $status, $field ) = split /\t/msx, $line;
    return if $tag ne 'R' || $number < 29 || $number > 59;
    my ( $name, $module ) = @{ $FUNCTIONS[ $number - 29 ] };
    my $perl_name = $type eq 'f32' ? "${name}_f32" : $name;
    my $code      = Math::RiceMath::ChemProps->can($perl_name);
    if ( !$seen{$perl_name}++ ) { ok( $code, "$perl_name is available" ) }
    return if !$code;
    my $label = "$perl_name case $case";

    if ( $status == 0 ) {
        return if $bits{$perl_name} && keys %{ $bits{$perl_name} } >= 2;
        return if $bits{$perl_name}{$args}++;
        my @args = arguments( $name, decode_bits($args) );
        is( output_bits( $name, $type, $code->(@args) ), $expected, "$label Rust bits" );
    }
    else {
        return if $errors{"$type $module"}++;
        my @args  = arguments( $name, decode_bits($args) );
        my $error = dies { $code->(@args) };
        my $kind  = $status & 255;
        my $class = $kind == 2 ? 'NoValue' : 'InvalidInput';
        isa_ok( $error, ["Math::RiceMath::ChemProps::Error::$class"], "$label class" );
        my $detail = c_detail( $name, $type, @args );
        is( $error->status,    $status,                  "$label status" );
        is( $error->kind,      $kind,                    "$label kind" );
        is( $error->position,  int( $status / 256 ) - 1, "$label position" );
        is( $error->field,     $field eq q{-} ? q{}        : $field,          "$label field" );
        is( $error->kind_name, $kind == 2     ? 'no_value' : 'invalid_input', "$label kind name" );
        is( $error->reason,    $detail->reason =~ s/\0.*//msxr, "$label C reason" );

        for my $numeric (qw(expected found index expected_value found_value)) {
            is( $error->$numeric, undef, "$label unset $numeric" );
        }
    }
    return;
}

for my $line ( split /\n/msx, slurp($results) ) { check_row($line) }

for my $row (@FUNCTIONS) {
    for my $suffix ( q{}, '_f32' ) {
        my $name = $row->[0] . $suffix;
        is( scalar keys %{ $bits{$name} // {} }, 2, "$name has two distinct valid inputs" );
    }
}
for my $type (qw(f64 f32)) {
    for my $group (@GROUPS) { ok( $errors{"$type $group->[0]"}, "$type $group->[0] error tested" ) }
}

# Given empty text or a comment, when parsed, then the owned record is zeroed
# and cannot be evaluated. Both twins keep the C record's double layout.
sub check_empty_records {
    for my $suffix ( q{}, '_f32' ) {
        my $parse = Math::RiceMath::ChemProps->can( 'parse_record' . $suffix );
        my $eval  = Math::RiceMath::ChemProps->can( 'record_eval' . $suffix );
        return if !$parse || !$eval;
        for my $line ( q{}, '   ', '  # caller comment' ) {
            my $empty = $parse->($line);
            is( [   ( map { $empty->$_ } qw(present form count tmin tmax) ),
                    @{ $empty->coefficients }
                ],
                [ (0) x 13 ],
                'empty numeric record'
            );
            my $error = dies { $eval->( $empty, 300 ) };
            isa_ok( $error, ['Math::RiceMath::ChemProps::Error::InvalidInput'] );
            is( $error->field, 'record', 'absent record error field' );
        }
    }
    return;
}
check_empty_records();

# Given all exported names, when reading POD, then each has a documented signature.
my $pm = File::Spec->catfile( $FindBin::Bin, File::Spec->updir, 'lib', 'Math', 'RiceMath',
    'ChemProps.pm' );
my $pod    = slurp($pm);
my @no_pod = grep { ( my $n = $_ ) =~ s/_f32\z//msx; index( $pod, "$n(" ) < 0 }
    @Math::RiceMath::ChemProps::EXPORT_OK;
is( \@no_pod, [], 'every export has POD' );
done_testing;

1;
