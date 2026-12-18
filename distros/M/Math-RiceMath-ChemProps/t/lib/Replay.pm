package Replay;

use strict;
use warnings;

use Carp   qw(croak);
use Encode ();
use Exporter 'import';
use Math::RiceMath::ChemProps ();

our @EXPORT_OK = qw(read_results bits_of double_of replay_row FUNCTION_NAMES);

# Function names in the order of the numbers of the native results; the number 0 has no row.
my @NAMES = qw(
    is_inchikey cg_tc cg_pc cg_vc cg_tb cg_tm cg_omega rackett_volume rackett_volume_ref
    costald_volume dippr_100 dippr_101 dippr_102 dippr_104 dippr_105 dippr_106 dippr_107
    group_sum joback_tb joback_tm joback_tc joback_pc joback_vc joback_hf joback_gf
    joback_hvap joback_hfus joback_cp joback_viscosity lydersen_tc lydersen_pc lydersen_vc
    nasa7_cp_r nasa7_h_rt nasa7_s_r nasa9_cp_r nasa9_h_rt nasa9_s_r shomate_cp
    shomate_enthalpy shomate_entropy letsou_stiel_viscosity chapman_enskog_viscosity
    sato_riedel_conductivity eucken_conductivity eucken_modified_conductivity
    antoine_pressure antoine_temperature wagner_pressure wagner36_pressure
    lee_kesler_pressure ambrose_walton_pressure acentric_factor lee_kesler_acentric
    watson_enthalpy pitzer_enthalpy riedel_enthalpy chen_enthalpy parse_record record_eval
);

# Public sub and the positions (in the flat argument list) that hold integers.
my %INTEGER_AT = ( group_sum => [0], record_eval => [ 0, 1, 2 ] );

sub FUNCTION_NAMES { return @NAMES }

sub read_results {
    my $path = $ENV{RICEMATH_CHEM_PROPS_RESULTS};
    croak 'RICEMATH_CHEM_PROPS_RESULTS must name the native fixture results'
        if !defined $path || $path eq q{};
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "close $path: $!";
    chomp @lines;
    my $final = pop @lines // q{};
    croak "missing END line in $path" if $final !~ /\AEND\ \d+\z/msx;
    return ( $final =~ s/\AEND\ //msxr, \@lines );
}

sub bits_of {
    my ($value) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub double_of {
    my ($hex) = @_;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H16', $hex;
}

sub _flat_arguments {
    my ( $name, $hex ) = @_;
    my @flat = $hex eq q{-} ? () : map { double_of($_) } split /,/msx, $hex;
    for my $i ( @{ $INTEGER_AT{$name} // [] } ) { $flat[$i] = int $flat[$i] }
    return @flat;
}

sub _record_from {
    my (@flat) = @_;
    my $r = Math::RiceMath::ChemProps::FFI::Record->new;
    for my $field (qw(present form count tmin tmax)) { $r->$field( shift @flat ) }
    $r->coefficients( \@flat );
    return $r;
}

sub _arguments {
    my ( $name, @flat ) = @_;
    return Encode::decode( 'UTF-8', pack 'C*', @flat )    if $name eq 'parse_record';
    return ( _record_from( splice @flat, 0, 13 ), @flat ) if $name eq 'record_eval';
    if ( $name eq 'group_sum' ) {
        my $n = shift @flat;
        return ( [ splice @flat, 0, $n ], [@flat] );
    }
    my @args;
    for my $spec ( @{ $Math::RiceMath::ChemProps::SPEC{$name} } ) {
        push @args, $spec =~ /:(\d+)\z/msx ? [ splice @flat, 0, $1 ] : shift @flat;
    }
    return ( @args, @flat );
}

sub _result_bits {
    my ( $name, $value ) = @_;
    my @values
        = $name eq 'parse_record'
        ? ( ( map { $value->$_ } qw(present form count tmin tmax) ), @{ $value->coefficients } )
        : ($value);
    return join q{,}, map { bits_of($_) } @values;
}

# Returns (status, bits, detail) of one native row replayed through the public sub.
sub replay_row {
    my ( $type, $number, $hex ) = @_;
    my $name = $NAMES[$number] // croak "no table entry for function $number";
    my $code = Math::RiceMath::ChemProps->can( $type eq 'f32' ? "${name}_f32" : $name )
        or croak "no public sub for $name";
    my @args = _arguments( $name, _flat_arguments( $name, $hex ) );
    my @bits;
    my $ok = eval { @bits = ( _result_bits( $name, scalar $code->(@args) ) ); 1 };
    return ( 0, $bits[0], q{-} ) if $ok;
    my $error = $@;
    return ( -1, q{-}, "not a ChemProps error: $error" )
        if !ref $error || !$error->isa('Math::RiceMath::ChemProps::Error');
    my $field = $error->field;
    return ( $error->status, q{-}, defined $field && $field ne q{} ? $field : q{-} );
}

1;

__END__

=head1 NAME

Replay - native fixture replay helpers for the Perl binding tests

=head1 DESCRIPTION

Reads the results file named by C<RICEMATH_CHEM_PROPS_RESULTS>, including its
final C<END> count. Decodes hexadecimal argument bits and replays each row
through the public Perl functions, returning status, result bits and detail
field for comparison with the Rust core.

C<FUNCTION_NAMES> lists functions in native number order. Function zero,
C<is_inchikey>, has no fixture row.

=cut
