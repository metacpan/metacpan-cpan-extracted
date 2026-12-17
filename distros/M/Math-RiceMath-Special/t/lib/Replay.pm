package Replay;
use 5.020;
use strict;
use warnings;
use autodie;
use Carp                    qw(croak);
use Scalar::Util            qw(blessed);
use Math::RiceMath::Special ();

# Each entry names a public function and the zero-based integer argument positions.
my %integer_positions = (
    (   map { $_ => [] }
            qw(
            gamma ln_gamma gamma_sign digamma trigamma beta ln_beta gamma_ratio pochhammer
            erf erfc erfcx erf_inv erfc_inv dawson gamma_p gamma_q gamma_p_inv gamma_q_inv
            beta_inc beta_inc_inv erfi ln_erfc normal_cdf ln_normal_cdf normal_quantile
            normal_quantile_upper ln_normal_quantile binomial ln_binomial ln_pochhammer
            beta_inc_c student_t_cdf f_cdf f_sf binomial_cdf expint_e1 hurwitz_zeta zeta
            zetac dilog dirichlet_eta
            )
    ),
    expint_en => [0],
    polygamma => [0],
);
my %functions;
for my $name ( keys %integer_positions ) {
    for my $precision (qw(f64 f32)) {
        my $public = $name . ( $precision eq "f32" ? "_f32" : q{} );
        $functions{$name}{$precision}
            = [ Math::RiceMath::Special->can($public), $integer_positions{$name} ];
    }
}

sub emitted_names {
    return qw(gamma ln_gamma gamma_sign digamma trigamma beta ln_beta gamma_ratio
        pochhammer erf erfc erfcx erf_inv erfc_inv dawson gamma_p gamma_q
        gamma_p_inv gamma_q_inv beta_inc beta_inc_inv);
}

sub from_bits {
    my ($bits) = @_;
    croak "invalid f64 bits: $bits" if $bits !~ /\A[0-9a-f]{16}\z/xms;
    my $integer = ( hex substr $bits, 0, 8 ) << 32 | hex substr $bits, 8, 8;
    return unpack "d<", pack "Q<", $integer;
}

sub bits {
    my ($value) = @_;
    return sprintf "%016x", unpack "Q<", pack "d<", $value;
}

sub bits_f32 {
    my ($value) = @_;
    return sprintf "%08x", unpack "L<", pack "f<", $value;
}

sub read_rows {
    my $path = $ENV{RICEMATH_SPECIAL_RESULTS};
    croak "RICEMATH_SPECIAL_RESULTS must name the Rust fixture results file"
        if !defined $path || $path eq q{};
    open my $handle, "<", $path;
    my @lines = <$handle>;
    close $handle;
    my ( @rows, $end );
    my $number = 0;
    for my $line (@lines) {
        $number++;
        chomp $line;
        croak "record after END at line $number" if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) {
            $end = 0 + $1;
            next;
        }
        my @fields = split /\t/xms, $line, -1;
        croak "invalid R record at line $number"  if @fields != 8 || shift @fields ne "R";
        croak "unknown precision at line $number" if $fields[0] !~ /\Af(?:32|64)\z/xms;
        croak "unknown function at line $number"  if !exists $functions{ $fields[1] };
        croak "invalid status at line $number"    if $fields[4] !~ /\A[0-9]+\z/xms;
        push @rows, \@fields;
    }
    croak "missing END record" if !defined $end;
    return ( \@rows, $end );
}

sub compare_row {
    my ($row) = @_;
    my ( $precision, $name, $id, $input, $status, $result, $field ) = @{$row};
    my $entry = $functions{$name}{$precision};
    return "missing public function $name/$precision" if !$entry || !$entry->[0];
    my @args = map { from_bits($_) } split /,/xms, $input;
    for my $position ( @{ $entry->[1] } ) {
        return "invalid integer argument $position" if $args[$position] != int $args[$position];
        $args[$position] = int $args[$position];
    }
    my ( $value, $error );
    {
        local $@ = q{};
        my $ok = eval { $value = $entry->[0]->(@args); 1; };
        $error = $@ if !$ok;
    }
    my $structured = blessed($error) && $error->isa("Math::RiceMath::Special::Error");
    return "unexpected exception: $error" if defined $error && !$structured;
    my $actual_status = $structured ? $error->status : 0;
    return "status $actual_status != $status" if $actual_status != $status;
    if ($status) {
        my $expected = $field eq "-" ? q{} : $field;
        return "field " . $error->field . " != $expected" if $error->field ne $expected;
        return;
    }
    my $actual = bits($value);
    return "result bits $actual != $result" if $actual ne $result;
    if ( $precision eq "f32" ) {
        my $expected = from_bits($result);
        return "f32 result bits differ" if bits_f32($value) ne bits_f32($expected);
    }
    return;
}

1;
__END__
=head1 NAME

Replay - Compare native Rust fixture results with public Perl functions

=head1 DESCRIPTION

Reads the gate result protocol, including its final END count. Arguments and
results use hexadecimal f64 bits, including widened f32 values. The dispatch
table preserves unsigned integer arguments for both precisions.

=cut
