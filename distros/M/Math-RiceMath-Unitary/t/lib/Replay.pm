package Replay;
use strict;
use warnings;
use Carp 'croak';
use Exporter 'import';
use Math::RiceMath::Unitary ();
our @EXPORT_OK = qw(read_rows replay_row function_names bits64 bits32 values_from_hex);

# Each function: [ argument layout, result type ]. Layout letters: S rest as scalars,
# V one real array, M2 and M4 one matrix, U dimension and one slice, W dimension and two slices.
my %function = (
    average_gate_fidelity    => [ ['W'],          'T' ],
    average_gate_infidelity  => [ ['W'],          'T' ],
    canonical_gate           => [ ['S'],          'M4' ],
    frobenius_distance       => [ ['W'],          'T' ],
    from_magic_basis         => [ ['M4'],         'M4' ],
    kak_decompose            => [ ['M4'],         'Kak' ],
    kron                     => [ [ 'M2', 'M2' ], 'M4' ],
    kron_factor              => [ ['M4'],         'Local' ],
    magic_basis              => [ ['M4'],         'M4' ],
    makhlin_from_weyl        => [ ['V'],          'T3' ],
    makhlin_invariants       => [ ['M4'],         'T3' ],
    phase_invariant_distance => [ ['W'],          'T' ],
    process_fidelity         => [ ['W'],          'T' ],
    rx                       => [ ['S'],          'M2' ],
    ry                       => [ ['S'],          'M2' ],
    rz                       => [ ['S'],          'M2' ],
    special_unitary          => [ ['M4'],         'Special' ],
    symmetric_unitary_eigen  => [ ['M4'],         'Eigen' ],
    trace_overlap            => [ ['W'],          'Complex' ],
    u3                       => [ ['S'],          'M2' ],
    u3_angles                => [ ['M2'],         'Euler' ],
    unitarity_defect         => [ ['U'],          'T' ],
    weyl_chamber             => [ ['V'],          'Chamber' ],
    weyl_coordinates         => [ ['M4'],         'T3' ],
    zxz_angles               => [ ['M2'],         'Euler' ],
    zyz_angles               => [ ['M2'],         'Euler' ],
);

# Field order of record results, the order of the C structures.
my %fields = (
    Euler   => [qw(theta phi lambda phase)],
    Chamber => [qw(theta raw c moves count)],
    Local   => [qw(phase a b)],
    Complex => [qw(re im)],
    Eigen   => [qw(phases o)],
    Kak     => [qw(phase a0 a1 c b0 b1)],
    Special => [qw(x g)],
    M2      => ['m'],
    M4      => ['m'],
    x       => ['m'],
);
my %width = ( M2 => 8, M4 => 32 );

sub function_names { my @names = sort keys %function; return @names; }

sub bits64 { my ($value) = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $value; }
sub bits32 { my ($value) = @_; return sprintf '%08x',  unpack 'L<', pack 'f<', $value; }

sub values_from_hex {
    my ($text) = @_;
    return () if $text eq q{-};
    return map { unpack 'd>', pack 'H16', sprintf '%016s', $_ } split m{,}x, $text;
}

sub read_rows {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    my @lines = <$fh>;
    close $fh or croak "cannot close $path: $!";
    chomp @lines;
    my $end = pop @lines;
    my ($count) = defined $end ? ( $end =~ m{\AEND[ ](\d+)\z}x ) : ();
    croak 'the last line is not END' if !defined $count;
    return ( $count, map { [ split m{\t}x, $_, -1 ] } @lines );
}

sub arguments {
    my ( $layout, @values ) = @_;
    my @args;
    for my $kind ( @{$layout} ) {
        if    ( $kind eq 'S' ) { push @args, splice @values; }
        elsif ( $kind eq 'V' ) { push @args, [ splice @values ]; }
        elsif ( $kind =~ m{\AM([24])\z}x ) {
            my $count = $kind eq 'M2' ? 8 : 32;
            push @args, { m => [ splice @values, 0, $count ] };
        }
        else {
            my ( $d, $length ) = splice @values, 0, 2;
            my @u = splice @values, 0, 2 * $length;
            push @args, int $d, \@u;
            push @args, [ splice @values ] if $kind eq 'W';
        }
    }
    return @args;
}

sub flatten {
    my ( $type, $value ) = @_;
    return map { flatten( $type, $_ ) } @{$value} if ref $value eq 'ARRAY';
    if ( ref $value eq 'HASH' ) {
        my $order = $fields{$type} or croak "no field order for $type";
        return map { flatten( $_, $value->{$_} ) } @{$order};
    }

    # Preserve floating-point bits, including the sign of zero, for replay comparisons.
    return $value;
}

# Replays one R line. Returns the empty string when equal, else a difference text.
sub replay_row {
    my ($row) = @_;
    my ( $tag, $precision, $name, $where, $input, $code, $expected, $field ) = @{$row};
    return "bad row $where" if @{$row} != 8 || $tag ne 'R' || $precision !~ m{\Af(?:32|64)\z}x;
    my $entry = $function{$name} or return "$precision $name $where: unknown function";
    my $sub   = Math::RiceMath::Unitary->can( $precision eq 'f32' ? "${name}_f32" : $name )
        or return "$precision $name $where: no public sub";
    my @args   = arguments( $entry->[0], values_from_hex($input) );
    my $result = eval { $sub->(@args) };
    if ( my $error = $@ ) {
        return "$precision $name $where: unexpected exception $error"
            if !ref $error || !$error->can('status');
        my $actual = $error->field // q{};
        $actual = q{-} if $actual eq q{};
        return
              "$precision $name $where: code "
            . $error->status
            . " field $actual, want $code $field"
            if $error->status != $code || $actual ne $field;
        return q{};
    }
    return "$precision $name $where: status 0, want $code" if $code != 0;
    my @flat = flatten( $entry->[1], $result );
    if ( $precision eq 'f32' ) {
        my @bad = grep { bits32($_) ne bits32( unpack 'f<', pack 'f<', $_ ) } @flat;
        return "$precision $name $where: result is not single precision" if @bad;
    }
    my $actual = join q{,}, map { bits64($_) } @flat;
    return "$precision $name $where: bits $actual, want $expected" if $actual ne $expected;
    return q{};
}

1;

__END__

=head1 NAME

Replay - helpers for the fixture replay test

=head1 DESCRIPTION

Reads the fixture results file and compares status, result bits and detail
fields through the public subs of Math::RiceMath::Unitary.

=cut
