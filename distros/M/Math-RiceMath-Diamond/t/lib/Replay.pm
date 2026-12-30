package Replay;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use Math::RiceMath::Diamond;

# Numbered transport order from wasm/src/lib.rs. D marks integer positions;
# R marks a real scalar; r/c are real/complex lists; + reads a length prefix.
my @functions = (
    [ 'pauli_diagonal_diamond',                    'D r' ],
    [ 'pauli_channel_diamond',                     'D r+ r' ],
    [ 'qubit_ptm_diamond',                         'r+ r' ],
    [ 'depolarizing_diamond',                      'D R R' ],
    [ 'unitary_diamond_from_phases',               'r' ],
    [ 'unitary_diamond_qubit',                     'c+ c' ],
    [ 'unitary_discrimination_from_phases',        'R r' ],
    [ 'unitary_discrimination_qubit',              'R c+ c' ],
    [ 'hermitian_eigenvalues',                     'D c', 'v' ],
    [ 'hermitian_eigen',                           'D c', 'vc' ],
    [ 'psd_sqrt',                                  'D c', 'c' ],
    [ 'trace_norm',                                'D c' ],
    [ 'operator_norm',                             'D c' ],
    [ 'helstrom_success',                          'D R c+ c' ],
    [ 'choi_from_kraus',                           'D D c', 'p' ],
    [ 'choi_of_unitary',                           'D c',   'u' ],
    [ 'choi_output_trace',                         'D D c', 'c' ],
    [ 'diamond_bounds',                            'D D c' ],
    [ 'diamond_distance_bounds',                   'D D c+ c' ],
    [ 'diamond_lower_at',                          'D D c+ c' ],
    [ 'diamond_lower_product',                     'D D c+ c' ],
    [ 'pauli_twirl',                               'D c', 't' ],
    [ 'average_gate_fidelity',                     'D c' ],
    [ 'schatten_norm',                             'D R c' ],
    [ 'state_fidelity',                            'D c+ c' ],
    [ 'weyl_channel_diamond',                      'D r+ r' ],
    [ 'dephasing_diamond',                         'D R R' ],
    [ 'weyl_channel_choi',                         'D r', 'u' ],
    [ 'pauli_transfer_matrix',                     'D c', 'm' ],
    [ 'process_fidelity',                          'D c' ],
    [ 'unitarity',                                 'D c' ],
    [ 'unitary_diamond_copies_from_phases',        'D r' ],
    [ 'unitary_discrimination_copies_from_phases', 'R D r' ],
    [ 'copies_for_perfect_discrimination',         'r' ],
    [ 'pauli_channel_discrimination',              'R D r+ r' ],
    [ 'depolarizing_discrimination',               'R D R R' ],
    [ 'qubit_ptm_discrimination',                  'R r+ r' ],
);

# Parameter names of each C function, in C order (the status of the C library counts them).
my @c_params = (
    'n c c_len out',
    'n p p_len q q_len out',
    'a a_len b b_len out',
    'd p q out',
    'phases phases_len out',
    'u u_len v v_len out',
    'prior phases phases_len out',
    'prior u u_len v v_len out',
    'd a a_len values values_len',
    'd a a_len values values_len vectors vectors_len',
    'd a a_len out out_len',
    'd a a_len out',
    'd a a_len out',
    'd prior rho rho_len sigma sigma_len out',
    'd_in d_out kraus kraus_len out out_len',
    'd u u_len out out_len',
    'd_in d_out j j_len out out_len',
    'd_in d_out j j_len out',
    'd_in d_out j1 j1_len j2 j2_len out',
    'd_in d_out j j_len sigma sigma_len out',
    'd_in d_out j j_len ket ket_len out',
    'n j j_len out out_len',
    'd j j_len out',
    'd a a_len p out',
    'd rho rho_len sigma sigma_len out',
    'd p p_len q q_len out',
    'd p q out',
    'd p p_len out out_len',
    'n j j_len out out_len',
    'd j j_len out',
    'n j j_len out',
    'phases phases_len copies out',
    'prior phases phases_len copies out',
    'phases phases_len out',
    'prior n p p_len q q_len out',
    'prior d p q out',
    'prior a a_len b b_len out',
);

# Parameter names of the transport order (PARAMS of wasm/src/lib.rs), which the native status counts.
my @t_params = (
    'n c',
    'n p q',
    'a b',
    'd p q',
    'phases',
    'u v',
    'prior phases',
    'prior u v',
    'd a',
    'd a',
    'd a',
    'd a',
    'd a',
    'd prior rho sigma',
    'd_in d_out kraus',
    'd u',
    'd_in d_out j',
    'd_in d_out j',
    'd_in d_out j1 j2',
    'd_in d_out j sigma',
    'd_in d_out j ket',
    'n j',
    'd j',
    'd p a',
    'd rho sigma',
    'd p q',
    'd p q',
    'd p',
    'n j',
    'd j',
    'n j',
    'copies phases',
    'prior copies phases',
    'phases',
    'prior n p q',
    'prior d p q',
    'prior a b',
);

# Status of the C library as the native producer writes it: the kind, plus 256 times the
# 1-based position of the named argument in the transport order, when it has one there.
sub logical_status {
    my ( $id, $status ) = @_;
    my $at = $status >> 8;
    return $status if !$at;
    my @c    = split /\s+/x, $c_params[$id];
    my @t    = split /\s+/x, $t_params[$id];
    my ($ix) = grep { $t[$_] eq $c[ $at - 1 ] } 0 .. $#t;
    return ( $status & 255 ) + ( defined $ix ? 256 * ( $ix + 1 ) : 0 );
}

sub from_bits {
    my ($hex) = @_;
    croak "invalid transport bits: $hex" if $hex !~ /\A[0-9a-f]{16}\z/x;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $hex;
}

sub to_bits {
    my ( $value, $type ) = @_;

    # Rust widens f32 results to f64 for transport. Integer results remain exact.
    $value = unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $value if $type eq 'f32';
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub arguments {
    my ( $id, @values ) = @_;
    my ( $name, $layout, $output ) = @{ $functions[$id] };
    my @args;
    for my $kind ( split /\s+/x, $layout ) {
        if ( $kind eq 'D' || $kind eq 'R' ) {
            push @args, shift @values;
            next;
        }
        my $complex = $kind =~ /c/x;
        my $count   = $kind =~ /\+/x ? ( shift @values ) * ( $complex ? 2 : 1 ) : @values;
        my @items   = splice @values, 0, $count;
        push @args, $complex ? [ map { [ splice @items, 0, 2 ] } 1 .. @items / 2 ] : [@items];
    }
    croak "unused arguments for $name" if @values;

    # These public signatures put the list before the trailing scalar.
    @args[ 1, 2 ] = @args[ 2, 1 ] if $id == 23 || $id == 32;
    @args[ 0, 1 ] = @args[ 1, 0 ] if $id == 31;
    if ( defined $output ) {
        my $d = $args[0] > 16  ? 16       : $args[0];
        my $o = $output eq 'p' ? $args[1] : 0;
        $o = 16 if $o > 16;
        my $n     = $d > 2 ? 2 : $d;
        my %sizes = (
            c  => $d**2,
            vc => $d**2,
            p  => ( $d * $o )**2,
            u  => $d**4,
            t  => 4**$n,
            m  => 16**$n
        );
        push @args, [ (0) x $d ] if $output =~ /v/x;
        if ( $output ne 'v' ) {
            my $size = $sizes{$output};
            push @args, $output =~ /[tm]/x
                ? [ (0) x $size ]
                : [ map { [ 0, 0 ] } 1 .. $size ];
        }
    }
    return \@args;
}

sub flatten {
    my ($value) = @_;
    return map { flatten($_) } @{$value} if ref $value eq 'ARRAY';
    return @{$value}{qw(lower upper)}    if ref $value eq 'HASH';
    return ($value);
}

sub replay_row {
    my ($row) = @_;
    my ( $type, $id, $case, $input, $expected, $status, $field ) = @{$row};
    croak "unknown precision: $type" if $type ne 'f64' && $type ne 'f32';
    croak "unknown function: $id"    if $id !~ /\A\d+\z/x || $id >= @functions;
    my $name   = $functions[$id][0] . ( $type eq 'f32' ? '_f32' : q{} );
    my @values = $input eq '-' ? () : map { from_bits($_) } split /,/x, $input;
    my $args   = arguments( $id, @values );
    my ( $got_status, $got_field, $bits ) = ( 0, '-', '-' );
    my $ok = eval {
        my $result = Math::RiceMath::Diamond->can($name)->( @{$args} );
        $bits = join q{,}, map { to_bits( $_, $id == 33 ? 'f64' : $type ) } flatten($result);
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::Diamond::Error');
        $got_status = logical_status( $id, $error->status );
        $got_field  = length $error->field ? $error->field : '-';
    }
    my @why;
    push @why, "status $got_status, native $status" if $got_status != $status;
    push @why, "field $got_field, native $field"    if $got_field ne $field;
    push @why, "bits $bits, native $expected"       if $bits ne $expected;
    return ( "$type:$id", "$name $case", join '; ', @why );
}

sub read_lines {
    my ($path) = @_;
    open my $fh, '<', $path or croak "native results $path: $!";
    my @lines = <$fh>;
    close $fh or croak "close native results: $!";
    return @lines;
}

sub run {
    my ($path) = @_;
    my $report = { rows => 0, equal => 0, failed => 0, differences => [], missing => [] };
    my %seen;
    for my $line ( read_lines($path) ) {
        chomp $line;
        if ( $line =~ /\AEND\s(\d+)\z/x ) {
            croak 'duplicate END' if defined $report->{end};
            $report->{end} = 0 + $1;
            next;
        }
        croak 'data after END' if defined $report->{end};
        my ( $tag, @row ) = split /\t/x, $line, -1;
        croak 'invalid R line' if $tag ne 'R' || @row != 7;
        $report->{rows}++;
        my ( $key, $label, $why ) = replay_row( \@row );
        $seen{$key}++;
        if ( length $why ) {
            $report->{failed}++;
            push @{ $report->{differences} }, "row $report->{rows} $label: $why"
                if @{ $report->{differences} } < 10;
        }
        else { $report->{equal}++; }
    }
    croak 'native results have no END' if !defined $report->{end};
    for my $type (qw(f64 f32)) {
        for my $id ( 0 .. $#functions ) {
            push @{ $report->{missing} }, "$type $functions[$id][0]" if !$seen{"$type:$id"};
        }
    }
    return $report;
}
1;
__END__
=head1 NAME

Replay - replay native fixture results through the public Perl functions

=cut
