package Replay;
use strict;
use warnings;
use Carp                        qw(croak);
use Scalar::Util                qw(blessed);
use Math::RiceMath::Conjunction ();

# Rust FUNCTION_NAMES order; kinds describe public arguments rather than C pointers.
my @catalog = (
    [ closest_approach         => [qw(state state)] ],
    [ encounter_frame          => [qw(state state)] ],
    [ rtn_frame                => [qw(state)] ],
    [ cov_rtn_to_inertial      => [qw(state cov3)] ],
    [ cov_inertial_to_rtn      => [qw(state cov3)] ],
    [ encounter_plane          => [qw(state state cov3 cov3)] ],
    [ principal_2d             => [qw(value value value)] ],
    [ mahalanobis_2d           => [qw(encounter)] ],
    [ pc_small_radius          => [qw(encounter value)] ],
    [ normal_interval          => [qw(value value)] ],
    [ normal_centred           => [qw(value value)] ],
    [ pc_foster                => [qw(encounter value)] ],
    [ pc_chan                  => [qw(encounter value)] ],
    [ pc_equal_area_square     => [qw(encounter value)] ],
    [ pc_max_small_radius      => [qw(encounter value)] ],
    [ apsis_gap                => [qw(value value value value)] ],
    [ encounter_duration       => [qw(value value value)] ],
    [ pc_orientation_bounds    => [qw(encounter value)] ],
    [ pc_max_major_axis        => [qw(encounter value)] ],
    [ pc_max_orientation_scale => [qw(encounter value)] ],
    [ pc_small_radius_scaled   => [qw(encounter value value)] ],
    [ pc_dilution_scales       => [qw(encounter value value)] ],
    [ normal_upper_tail        => [qw(value)] ],
    [ normal_upper_quantile    => [qw(value)] ],
    [ normal_quantile          => [qw(value)] ],
    [ ellipsoid_entry_exit     => [qw(vec3 vec3 vec3)] ],
    [ ellipsoid_duration       => [qw(vec3 vec3 vec3)] ],
    [ encounter_plane_rtn      => [qw(state state cov3 cov3)] ],
    [ relative_state_rtn       => [qw(state state)] ],
    [ miss_vector_rtn          => [qw(state state)] ],
);
my %functions;
for my $entry (@catalog) {
    my ( $name, $kinds ) = @{$entry};
    $functions{$name} = {
        kinds    => $kinds,
        integers => [],       # No current function has an integer argument.
        f64      => Math::RiceMath::Conjunction->can($name),
        f32      => Math::RiceMath::Conjunction->can( $name . '_f32' ),
    };
}

sub function_names {
    return map { $_->[0] } @catalog;
}

sub decode_bits {
    my ($words) = @_;
    croak 'Malformed bit words' if $words !~ /\A(?:[0-9a-f]{16}(?:[ ][0-9a-f]{16})*)?\z/xms;
    return map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $_ } split /[ ]/xms, $words;
}

sub value_bits {
    my ( $value, $precision ) = @_;
    return sprintf '%08x',  unpack 'L<', pack 'f<', $value if $precision eq 'f32';
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub read_records {
    my ($fh) = @_;
    my ( @rows, %cases, $end );
    while ( my $line = <$fh> ) {
        chomp $line;
        croak 'Record after END or duplicate END' if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) {
            $end = 0 + $1;
            next;
        }
        my @cells = split /\t/xms, $line, -1;
        croak 'Malformed R record' if @cells != 8;
        my ( $tag, $precision, $number, $case, $input, $expected, $status, $field ) = @cells;
        croak 'Invalid record tag or precision'
            if $tag ne 'R' || $precision !~ /\Af(?:32|64)\z/xms;
        croak 'Unknown function number'
            if $number !~ /\A(?:0|[1-9][0-9]*)\z/xms || $number >= @catalog;
        croak 'Invalid fixture status'
            if $status !~ /\A(?:0|[1-9][0-9]*)\z/xms || $status == 100;
        croak "Duplicate case $precision:$case" if $cases{"$precision:$case"}++;
        my @arguments = decode_bits($input);
        my @validated = decode_bits($expected);
        push @rows,
            {
            precision => $precision,
            function  => $catalog[$number][0],
            case      => $case,
            arguments => \@arguments,
            expected  => $expected,
            status    => 0 + $status,
            field     => $field,
            };
    }
    croak 'Missing END count' if !defined $end;
    return ( \@rows, $end );
}

sub load_records {
    my $path = $ENV{RICEMATH_CONJUNCTION_RESULTS};
    croak 'RICEMATH_CONJUNCTION_RESULTS must name the Rust fixture result file' if !$path;
    open my $fh, '<', $path or croak "Cannot open RICEMATH_CONJUNCTION_RESULTS: $!";
    my @result = read_records($fh);
    close $fh or croak "Cannot close RICEMATH_CONJUNCTION_RESULTS: $!";
    return @result;
}

sub call_arguments {
    my ($row)  = @_;
    my $entry  = $functions{ $row->{function} };
    my @values = @{ $row->{arguments} };
    my %sizes  = ( value => 1, state => 6, cov3 => 6, encounter => 5, vec3 => 3 );
    my @arguments;
    for my $kind ( @{ $entry->{kinds} } ) {
        my $size = $sizes{$kind};
        croak "Too few arguments: $row->{case}" if @values < $size;
        my @taken = splice @values, 0, $size;
        my $value;
        if ( $kind eq 'value' ) {
            $value = $taken[0];
        }
        elsif ( $kind eq 'state' ) {
            $value = { r => [ @taken[ 0 .. 2 ] ], v => [ @taken[ 3 .. 5 ] ] };
        }
        elsif ( $kind eq 'vec3' ) {
            $value = \@taken;
        }
        else {
            my @keys = $kind eq 'cov3' ? qw(xx xy xz yy yz zz) : qw(xm zm sxx sxz szz);
            my %fields;
            @fields{@keys} = @taken;
            $value = \%fields;
        }
        push @arguments, $value;
    }
    croak "Unused arguments: $row->{case}" if @values;
    for my $position ( @{ $entry->{integers} } ) {
        $arguments[$position] = int $arguments[$position];
    }
    return @arguments;
}

sub flatten {
    my ($value) = @_;
    return ($value)                      if !ref $value;
    return map { flatten($_) } @{$value} if ref $value eq 'ARRAY';
    my $keys = join q{ }, sort keys %{$value};
    for my $fields ( [qw(t miss speed)], [qw(x y z)], [qw(r v)], [qw(xx xy xz yy yz zz)],
        [qw(xm zm sxx sxz szz)], [qw(var_major var_minor angle)],
        [qw(pc k)],              [qw(lo hi)] )
    {
        next if join( q{ }, sort @{$fields} ) ne $keys;
        return map { flatten( $value->{$_} ) } @{$fields};
    }
    croak 'Unknown result record';
}

sub compare_call {
    my ($row) = @_;
    my $entry = $functions{ $row->{function} };
    my $call  = $entry->{ $row->{precision} };
    croak "Missing public sub: $row->{function} $row->{precision}" if !$call;
    my ( $status, $field, $bits ) = ( 0, '-', q{} );
    my @arguments = call_arguments($row);
    my $ok        = eval {

        # f32 results must be exact widened f64 words, just like the Rust emitter.
        $bits = join q{ }, map { value_bits( $_, 'f64' ) } flatten( $call->(@arguments) );
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::Conjunction::Error');
        $status = $error->status;
        $field  = $error->field || '-';
    }
    return if $status == $row->{status} && $field eq $row->{field} && $bits eq $row->{expected};
    return "$row->{precision}:$row->{function}:$row->{case}: "
        . "expected $row->{status}/$row->{field}/$row->{expected}; got $status/$field/$bits";
}

1;
__END__
=head1 NAME

Replay - Test-only reader and public Perl replay of native Rust fixture results

=head1 DESCRIPTION

Reads R records and the final END count from RICEMATH_CONJUNCTION_RESULTS.
Compares public scalar and record results in Rust field order, including widened
single precision words and error status and field. No oracle values are generated.

MIT OR Apache-2.0. Copyright Kevin J. Rice.

=cut
