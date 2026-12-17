package Replay;
use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use Carp    qw(croak);
use Math::RiceMath::Frame;

# ABI order, public names, and integer positions in flat inputs.
# Model integer positions depend on counts and are decoded separately.
my @functions = (
    [ frame_local_stiffness    => [] ],
    [ frame_global_stiffness   => [] ],
    [ truss_global_stiffness   => [] ],
    [ released_local_stiffness => [4] ],
    [ released_fixed_end       => [7] ],
    [ local_load               => [] ],
    [ projected_load           => [] ],
    [ fef_uniform              => [] ],
    [ fef_partial_uniform      => [] ],
    [ fef_point                => [] ],
    [ fef_couple               => [] ],
    [ fef_linear               => [] ],
    [ fef_axial_uniform        => [] ],
    [ fef_axial_point          => [] ],
    [ fef_thermal              => [] ],
    [ section_forces           => [] ],
    [ section_deflection       => [] ],
    [ ldlt_solve               => [0] ],
    [ work_len                 => [0] ],
    undef, undef,    # Reserved numbers, absent from the public API.
    [ truss_solve                      => [] ],
    [ bar_forces                       => [] ],
    [ frame_solve                      => [] ],
    [ member_end_forces                => [] ],
    [ section_forces_point             => [] ],
    [ section_forces_linear            => [] ],
    [ section_forces_couple            => [] ],
    [ section_deflection_point         => [] ],
    [ section_deflection_couple        => [] ],
    [ section_deflection_linear        => [] ],
    [ frame_local_geometric_stiffness  => [] ],
    [ frame_global_geometric_stiffness => [] ],
    [ frame_solve_with_axial           => [] ],
    [ frame_solve_p_delta              => [] ],
    [ frame_solve_prescribed           => [] ],
    [ check_slices                     => [ 0, 1, 2 ] ],
    [ timoshenko_local_stiffness       => [] ],
    [ timoshenko_global_stiffness      => [] ],
    [ spring_local_stiffness           => [] ],
    [ spring_fixed_end                 => [] ],
    [ truss_solve_imposed              => [] ],
    [ bar_forces_imposed               => [] ],
);

sub names {
    return map { $_->[0] } grep {defined} @functions;
}

sub number {
    my ($hex) = @_;
    croak "invalid float bits: $hex" if $hex !~ /\A[0-9a-f]{16}\z/msx;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $hex;
}

sub bits {
    my ( $value, $type ) = @_;
    return $type eq 'f32'
        ? sprintf '%08x', unpack 'L<', pack 'f<', $value
        : sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub encode {
    my ($values) = @_;
    return @{$values} ? join q{,}, map { bits( $_, 'f64' ) } @{$values} : '-';
}

sub take {
    my ( $raw, $count ) = @_;
    croak 'invalid record length' if $count < 0 || int($count) != $count || $count > @{$raw};
    return [ splice @{$raw}, 0, $count ];
}

sub model {
    my ( $raw, $truss ) = @_;
    my @keys = ( 'nodes', $truss ? 'bars' : 'members', 'supports', 'loads' );
    push @keys, 'member_loads' if !$truss;
    my $counts = take( $raw, scalar @keys );
    my @width  = ( 2, $truss ? 4 : 6, 7, 4, 7 );
    my @ints   = ( [], $truss ? [ 0, 1 ] : [ 0, 1, 5 ], [ 0, 1, 2, 3 ], [0], [0] );
    my %model;
    for my $j ( 0 .. $#keys ) {
        my @rows;
        for ( 1 .. $counts->[$j] ) {
            my $row = take( $raw, $width[$j] );
            $row->[$_] = int $row->[$_] for @{ $ints[$j] };
            push @rows, $row;
        }
        $model{ $keys[$j] } = \@rows;
    }
    return \%model;
}

sub model_inputs {
    my ( $base, $raw ) = @_;
    my $truss = $base =~ /(?:truss|bar_forces)/msx;
    my $m     = model( $raw, $truss );
    my $n     = @{ $m->{nodes} } * ( $truss ? 2 : 3 );
    my $ne    = @{ $m->{ $truss ? 'bars' : 'members' } };
    my @args  = ($m);
    if ( $base eq 'frame_solve_p_delta' ) {
        push @args, int( shift @{$raw} ), shift @{$raw}, [ (0) x $ne ];
    }
    push @args, take( $raw, shift @{$raw} ) if $base =~ /imposed/msx;
    push @args, take( $raw, scalar @{$raw} )
        if $base =~ /(?:with_axial|prescribed|truss_solve_imposed)/msx;
    if ( $base =~ /solve/msx ) {
        push @args, [ (0) x ( $n * ( $n + 1 ) ) ], [ (0) x $n ], [ (0) x $n ];
    }
    else {
        push @args, take( $raw, scalar @{$raw} ), [ (0) x ( $ne * ( $truss ? 1 : 6 ) ) ];
    }
    return @args;
}

sub inputs {
    my ( $base, $raw ) = @_;
    return model_inputs( $base, $raw )
        if $base =~ /\A(?:frame_solve|truss_solve|bar_forces|member_end_forces)/msx;
    if ( $base eq 'ldlt_solve' ) {
        my $n = shift @{$raw};
        return take( $raw, $n ), take( $raw, scalar @{$raw} );
    }
    if ( $base eq 'check_slices' ) {
        my ( $n, $w, $d ) = @{ take( $raw, 3 ) };
        return $n, take( $raw, $w ), take( $raw, $d ), take( $raw, scalar @{$raw} );
    }
    my %width = ( start => 2, end => 2, fef => 6, q => 6, d => 6, load => 4 );
    my @args;
    for my $arg ( @{ Math::RiceMath::Frame::FFI::arguments($base) } ) {
        push @args, $width{$arg} ? take( $raw, $width{$arg} ) : shift @{$raw};
    }
    return @args;
}

sub invoke {
    my ( $type, $row, $hex ) = @_;
    my ( $base, $integers ) = @{$row};
    my @raw = $hex eq '-' ? () : map { number($_) } split /,/msx, $hex;
    $raw[$_] = int $raw[$_] for @{$integers};
    my @args = inputs( $base, \@raw );
    croak 'unused arguments in record' if @raw;
    my $call = Math::RiceMath::Frame->can( $base . ( $type eq 'f32' ? '_f32' : q{} ) );
    croak "missing public function $base" if !$call;
    my $result = $call->(@args);

    if ( $base =~ /solve/msx && $base ne 'ldlt_solve' ) {
        my @out = ( @{ $args[-2] }, @{ $args[-1] } );
        push @out, @{ $args[3] }, $result if $base eq 'frame_solve_p_delta';
        return \@out;
    }
    return $args[-1]    if $base =~ /\A(?:bar_forces|member_end_forces)/msx;
    return $result->{b} if $base eq 'ldlt_solve';
    return []           if $base eq 'check_slices';
    return ref $result eq 'ARRAY' ? $result : [$result];
}

sub compare {
    my ($columns) = @_;
    my ( $tag, $type, $fn, $id, $args, $want, $status, $field ) = @{$columns};
    croak "invalid R record $id"
        if $tag ne 'R'
        || @{$columns} != 8
        || $type !~ /\Af(?:32|64)\z/msx
        || $fn   !~ /\A[0-9]+\z/msx
        || !$functions[$fn];
    my ( $got, $code, $input ) = ( '-', 0, '-' );
    my $ok = eval { $got = encode( invoke( $type, $functions[$fn], $args ) ); 1; };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !ref $error || !$error->isa('Math::RiceMath::Frame::Error');
        $code  = $error->status;
        $input = length $error->field ? $error->field : '-';
    }
    my $message
        = $code != $status || $got ne $want || $input ne $field
        ? "$type $fn $id: status $code/$status, field $input/$field, bits $got/$want"
        : undef;
    return ( "$type:$functions[$fn][0]", $message );
}

sub run {
    my ($path) = @_;
    open my $file, '<', $path;
    my @lines = <$file>;
    close $file;
    my %report = ( count => 0, differences => 0, seen => {}, messages => [] );
    for my $line (@lines) {
        chomp $line;
        croak 'END must be last' if defined $report{end};
        if ( $line =~ /\AEND[ ]([0-9]+)\z/msx ) {
            $report{end} = 0 + $1;
            next;
        }
        my ( $name, $message ) = compare( [ split /\t/msx, $line, -1 ] );
        $report{count}++;
        $report{seen}{$name}++;
        if ( defined $message ) {
            $report{differences}++;
            push @{ $report{messages} }, $message if $report{differences} <= 10;
        }
    }
    croak 'missing END count' if !defined $report{end};
    return \%report;
}
1;

__END__

=head1 NAME

Replay - Replay native fixture records through the public Perl functions

=head1 DESCRIPTION

Reads the Rust example's R records and final END count. The function table
maps ABI numbers to public Perl names and integer positions. Model records
and caller-owned solver buffers are reconstructed without invoking a private
binding. Results are compared as exact f64 bit strings, including widened
f32 results, together with the status and core error field.
C model slice-length arguments are removed from encoded status positions
before comparison with the Rust signature; unexpected length errors are fatal.

C<run> returns row counts, coverage, the difference count and at most ten
diagnostics. Malformed records, missing END and data after END are fatal.
Reserved function numbers 19 and 20 have no public implementation.

=cut
