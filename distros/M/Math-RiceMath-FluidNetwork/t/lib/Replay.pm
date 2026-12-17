package Replay;
#<<<
use strict;
use warnings;
use Carp qw(croak);
use Math::RiceMath::FluidNetwork ();

# Native catalogue order, public names and integer slot positions.
my @catalogue = (
    'emitter_flow', 'pressure_demand', 'reynolds', 'darcy_friction_factor',
    'darcy_weisbach_loss', 'colebrook_friction_factor', 'churchill_friction_factor',
    'haaland_friction_factor', 'hazen_williams_resistance', 'hazen_williams_loss',
    'work_len 0 1', 'check_slices', 'ldlt_solve', 'gga_solve', 'inp_counts',
    'inp_read', 'flow_unit_factor 0', 'manning_loss', 'minor_loss', 'pipe_loss 0 2 3 8',
    'pump_curve_one_point', 'pump_curve_three_points', 'pump_gain', 'pump_flow_at_head',
    'tank_area', 'tank_volume', 'tank_step', 'pattern_factor', 'curve_tank_volume',
    'curve_tank_level', 'tank_fill_time', 'curve_tank_fill_time', 'curve_tank_step', 'eps_run',
);
my @functions;
for my $entry (@catalogue) {
    my ( $name, @integers ) = split /[ ]/msx, $entry;
    push @functions, [ $name, Math::RiceMath::FluidNetwork->can($name), \@integers ];
}
my @junction = qw(elevation demand);
my @tank = qw(elevation init_level min_level max_level diameter);
my @pipe = qw(start end length diameter roughness minor_loss open);

sub function_count { return scalar @functions; }

sub decode_bits {
    my ($text) = @_;
    return [] if $text eq '-';
    my @words = split /,/msx, $text, -1;
    croak 'invalid double bits' if grep { !/\A[0-9a-f]{16}\z/msx } @words;
    return [ map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $_ } @words ];
}

sub encode_bits {
    my ($values) = @_;
    return join( q{,}, map { sprintf '%016x', unpack 'Q<', pack 'd<', $_ } @{$values} )
        || '-';
}

sub single {
    my ($value) = @_;
    return unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $value;
}

sub read_rows {
    my $path = $ENV{RICEMATH_FLUID_NETWORK_RESULTS};
    croak 'RICEMATH_FLUID_NETWORK_RESULTS must name the native fixture results' if !$path;
    open my $input, '<', $path or croak "RICEMATH_FLUID_NETWORK_RESULTS: $!";
    my $rows = parse_rows($input);
    close $input or croak "RICEMATH_FLUID_NETWORK_RESULTS: $!";
    return $rows;
}

sub parse_rows {
    my ($input) = @_;
    my ( @rows, $ended );
    while ( my $line = <$input> ) {
        chomp $line;
        croak 'data after END' if $ended;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/msx ) {
            croak 'END count differs from R count' if $1 != @rows;
            $ended = 1;
            next;
        }
        my @row = split /\t/msx, $line, -1;
        croak 'expected eight reference fields' if @row != 8;
        croak 'invalid reference record' if $row[0] ne 'R' || $row[1] !~ /\Af(?:32|64)\z/msx;
        croak 'case sequence' if $row[3] !~ /\A[0-9]+\z/msx || $row[3] != @rows;
        croak 'unknown function number' if $row[2] !~ /\A[0-9]+\z/msx || $row[2] >= @functions;
        croak 'invalid status' if $row[6] !~ /\A[0-9]+\z/msx;
        decode_bits($_) for @row[ 4, 5 ];
        push @rows, \@row;
    }
    croak 'missing END' if !$ended;
    return \@rows;
}

sub take {
    my ( $slots, $count ) = @_;
    croak 'short slot list' if $count < 0 || int($count) != $count || $count > @{$slots};
    return [ splice @{$slots}, 0, $count ];
}

sub size {
    my ($slots) = @_;
    my $value = take( $slots, 1 )->[0];
    croak 'invalid integer slot' if $value < 0 || int($value) != $value;
    return int $value;
}

sub numbers { my ($slots) = @_; return take( $slots, size($slots) ); }

sub decode_record {
    my ( $slots, $fields ) = @_;
    my %item;
    @item{ @{$fields} } = @{ take( $slots, scalar @{$fields} ) };
    return \%item;
}

sub records {
    my ( $slots, $fields ) = @_;
    return [ map { decode_record( $slots, $fields ) } 1 .. size($slots) ];
}

sub options { my ($slots) = @_; return decode_record( $slots, [qw(tolerance max_iterations)] ); }

sub network_call {
    my ( $name, $slots, $suffix ) = @_;
    my $net = { junctions => records( $slots, \@junction ),
        fixed => records( $slots, ['head'] ), pipes => records( $slots, \@pipe ) };
    my @extra;
    if ( $name eq 'gga_solve' ) {
        size($slots); # Host callback slot; the native reference uses the same pipe law.
        my $opts = options($slots);
        my $pipe_loss = Math::RiceMath::FluidNetwork->can("pipe_loss$suffix");
        my $loss = sub {
            my ( $index, $flow ) = @_;
            return $pipe_loss->( { kind => 0, viscosity => 0 }, $net->{pipes}[$index], $flow );
        };
        @extra = ( $loss, $opts );
    }
    my ( $work, $heads, $flows ) = ( numbers($slots), numbers($slots), take( $slots, scalar @{$slots} ) );
    return ( [ $net, @extra, $work, $heads, $flows ], sub {
        my ($stats) = @_;
        return [] if !@extra;
        return [ @{$heads}, @{$flows}, @{$stats}{qw(iterations change)} ];
    } );
}

sub id_offsets {
    my ($text) = @_;
    my ( %offsets, $section, $base );
    $base = 0;
    for my $line ( split /(?<=\n)/msx, $text ) {
        if ( $line =~ /\A[ \t]*\[([^]]+)\]/msx ) {
            $section = uc $1;
            last if $section eq 'END';
        } elsif ( defined $section && $line =~ /\A([ \t]*)([^;\s]+)/msx ) {
            $offsets{$section}{$2} = $base + length $1;
        }
        $base += length $line;
    }
    return \%offsets;
}

sub parser_call {
    my ($slots) = @_;
    my $text = pack 'C*', @{ numbers($slots) };
    my @groups = qw(junction reservoir tank pipe);
    my @plural = qw(junctions reservoirs tanks pipes);
    my @fields = ( \@junction, ['head'], \@tank, \@pipe );
    my %tables;
    for my $i ( 0 .. 3 ) {
        my $count = size($slots);
        $tables{ $groups[$i] . '_ids' } = [ map { +{} } 1 .. $count ];
        $tables{ $plural[$i] } = [ map { +{} } 1 .. $count ];
    }
    return ( [ $text, \%tables ], sub {
        my ($opts) = @_;
        my @out;
        my $offsets = id_offsets($text);
        for my $i ( 0 .. 3 ) {
            for my $id ( @{ $tables{ $groups[$i] . '_ids' } } ) {
                # Recover byte positions from section records without using expected bits.
                my $offset = $offsets->{ uc $plural[$i] }{$id};
                croak 'parsed ID absent from section' if !defined $offset;
                push @out, $offset, length $id;
            }
            for my $item ( @{ $tables{ $plural[$i] } } ) {
                push @out, @{$item}{ @{ $fields[$i] } };
            }
        }
        return [ @out, @{$opts}{qw(units headloss)} ];
    } );
}

sub eps_call {
    my ($slots) = @_;
    my $model = { junctions => records( $slots, \@junction ),
        reservoirs => records( $slots, ['head'] ), tanks => records( $slots, \@tank ),
        pipes => records( $slots, \@pipe ), law => decode_record( $slots, [qw(kind viscosity)] ),
        pattern => numbers($slots) };
    @{$model}{qw(pattern_step hydraulic_step steps)} = @{ take( $slots, 3 ) };
    my $opts = options($slots);
    my $buffers = { work => numbers($slots) };
    records( $slots, \@junction );
    records( $slots, ['head'] );
    my $results = { heads => numbers($slots), flows => numbers($slots),
        levels => take( $slots, scalar @{$slots} ) };
    return ( [ $model, $opts, $buffers, $results ], sub {
        return [ map { @{ $results->{$_} } } qw(heads flows levels) ];
    } );
}

sub arguments_for {
    my ( $name, $slots, $suffix ) = @_;
    return network_call( $name, $slots, $suffix ) if $name eq 'check_slices' || $name eq 'gga_solve';
    return parser_call($slots) if $name eq 'inp_read';
    return eps_call($slots) if $name eq 'eps_run';
    if ( $name eq 'ldlt_solve' ) {
        my ( $matrix, $rhs ) = ( numbers($slots), take( $slots, scalar @{$slots} ) );
        return ( [ $matrix, $rhs ], sub { return [ @{$matrix}, @{$rhs} ]; } );
    }
    if ( $name eq 'inp_counts' ) {
        return ( [ pack 'C*', @{ take( $slots, scalar @{$slots} ) } ], sub {
            my ($counts) = @_; return [ @{$counts}{qw(junctions reservoirs tanks pipes)} ];
        } );
    }
    my $head = leading_arguments( $name, $slots );
    return ( [ @{$head}, @{ take( $slots, scalar @{$slots} ) } ], undef );
}

sub leading_arguments {
    my ( $name, $slots ) = @_;
    return [ decode_record( $slots, [qw(kind viscosity)] ), decode_record( $slots, \@pipe ) ]
        if $name eq 'pipe_loss';
    return [ [ map { take( $slots, 2 ) } 1 .. 3 ] ] if $name eq 'pump_curve_three_points';
    return [ take( $slots, 3 ) ] if $name eq 'pump_gain' || $name eq 'pump_flow_at_head';
    return [ decode_record( $slots, \@tank ) ] if $name =~ /\Atank_/msx;
    return [ numbers($slots) ] if $name eq 'pattern_factor';
    if ( $name =~ /\Acurve_/msx ) {
        my $count = size($slots);
        return [ [ map { take( $slots, 2 ) } 1 .. $count ] ];
    }
    return [];
}

sub compare_row {
    my ($row) = @_;
    my ( $name, $function, $integers ) = @{ $functions[ $row->[2] ] };
    my $suffix = $row->[1] eq 'f32' ? '_f32' : q{};
    $function = Math::RiceMath::FluidNetwork->can("$name$suffix") if $suffix;
    croak "missing public function $name$suffix" if !$function;
    my $slots = decode_bits( $row->[4] );
    for my $position ( @{$integers} ) {
        my $value = $slots->[$position];
        croak 'invalid integer argument' if int($value) != $value;
        $slots->[$position] = int $value;
    }
    my ( $args, $collect ) = arguments_for( $name, $slots, $suffix );
    croak 'unconsumed slots' if @{$slots};
    my ( $status, $field, $results ) = ( 0, '-', [] );
    my $ok = eval {
        my $result = $function->( @{$args} );
        $results = $collect ? $collect->($result) : ref $result eq 'ARRAY' ? $result : [$result];
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !ref $error || !$error->isa('Math::RiceMath::FluidNetwork::Error');
        $status = $error->status;
        $field = $error->field || '-';
    }
    # The protocol encodes f32 results promoted to doubles, including integer outputs.
    my $bits = encode_bits($results);
    return q{} if $bits eq $row->[5] && $status == $row->[6] && $field eq $row->[7];
    return "$row->[1] $name case $row->[3]: $status/$field/$bits != $row->[6]/$row->[7]/$row->[5]";
}
#>>>
1;
__END__

=head1 NAME

Replay - Native fixture protocol adapters for Perl binding tests

=head1 DESCRIPTION

Reads the results named by C<RICEMATH_FLUID_NETWORK_RESULTS>, validates the
C<R> records and final C<END> count, and compares each call through the public
binding with its native status, result bits and detail field. The catalogue
stores function order and integer slot positions. Array and model adapters
reconstruct public arguments and collect mutable outputs in protocol order.
Bit helpers preserve double and single representations with explicit byte order.

=head1 LICENSE

MIT OR Apache-2.0

=cut
