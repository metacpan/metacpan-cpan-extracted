package Replay;
use strict;
use warnings;
use Carp                        qw(croak);
use Math::RiceMath::EnergyBasic ();

my %functions;

# The public export list supplies both precisions; retain each f64 entry once.
for my $name ( grep { !/_f32\z/xms } @Math::RiceMath::EnergyBasic::EXPORT_OK ) {
    $functions{$name} = [ Math::RiceMath::EnergyBasic->can($name), [] ];
}
$functions{degree_day_sum}[1]             = [ 1, 2 ];
$functions{degree_day_regression}[1]      = [3];
$functions{variable_base_fit}[1]          = [ 2, 5 ];
$functions{degree_days_hitchin_months}[1] = [3];
$functions{degree_days_from_bins}[1]      = [3];

sub function_names {
    my @names = sort keys %functions;
    return @names;
}

sub fixture_lines {
    my $path = $ENV{RICEMATH_ENERGY_BASIC_RESULTS};
    croak 'RICEMATH_ENERGY_BASIC_RESULTS must name the native fixture results'
        if !defined $path || $path eq q{};
    open my $fh, '<', $path or croak "Cannot read RICEMATH_ENERGY_BASIC_RESULTS=$path: $!";
    my @lines = <$fh>;
    close $fh or croak "Cannot close RICEMATH_ENERGY_BASIC_RESULTS=$path: $!";
    chomp @lines;
    return \@lines;
}

sub decode {
    my ($text) = @_;
    return [] if $text eq q{};
    croak 'Malformed argument bits'
        if $text !~ m{\A[0-9a-f]{16}(?:,[0-9a-f]{16})*\z}xms;
    return [ map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $_ } split /,/xms, $text ];
}

sub bits {
    my ($values) = @_;
    return join q{,}, map { sprintf '%016x', unpack 'Q<', pack 'd<', $_ } @{$values};
}

sub single_bits {
    my ($values) = @_;
    return join q{,}, map { sprintf '%08x', unpack 'L<', pack 'f<', $_ } @{$values};
}

# Scalar count, widths of length-prefixed arrays, and public argument permutation.
my %shapes = (
    degree_days_hitchin_months => [ 3, [2],            [ 3, 0, 1, 2 ] ],
    ach_from_decay_series      => [ 1, [ 1, 1 ],       [ 1, 2, 0 ] ],
    degree_day_regression      => [ 2, [ 1, 1 ],       [ 2, 3, 0, 1 ] ],
    variable_base_fit          => [ 4, [ 1, 1 ],       [ 4, 5, 0, 1, 2, 3 ] ],
    neutral_level              => [ 4, [3],            [ 4, 0, 1, 2, 3 ] ],
    stack_flows                => [ 4, [ 3, 1 ],       [ 4, 0, 1, 2, 3, 5 ] ],
    rc1_simulate               => [ 4, [ 1, 1, 1 ],    [ 0, 1, 2, 3, 4, 5, 6 ] ],
    rc1_heat_for_setpoints     => [ 4, [ 1, 1, 1 ],    [ 0, 1, 2, 3, 4, 5, 6 ] ],
    two_node_simulate          => [ 8, [ 1, 1, 1, 2 ], [ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 ] ],
    temperature_bins           => [ 2, [ 1, 1 ],       [ 2, 0, 1, 3 ] ],
    degree_days_from_bins      => [ 2, [ 1, 1 ],       [ 2, 3, 0, 1 ] ],
    bin_energy                 => [ 3, [ 1, 1 ],       [ 3, 4, 0, 1, 2 ] ],
);

sub shaped_arguments {
    my ( $name, $values ) = @_;
    my ( $count, $widths, $order ) = @{ $shapes{$name} };
    my @rest = @{$values};
    my @args = splice @rest, 0, $count;
    for my $width ( @{$widths} ) {
        my $len = shift @rest;
        croak 'Malformed list length'
            if !defined $len || $len < 0 || $len != int $len || @rest < $len * $width;
        my @list = splice @rest, 0, $len * $width;
        if ( $width > 1 ) {
            my @groups;
            while (@list) { push @groups, [ splice @list, 0, $width ]; }
            @list = @groups;
        }
        push @args, \@list;
    }
    croak 'Trailing list arguments' if @rest;
    return @args[ @{$order} ];
}

sub flatten {
    my ($value) = @_;
    return ref $value eq 'ARRAY' ? map { flatten($_) } @{$value} : ($value);
}

sub arguments {
    my ( $name, $values ) = @_;
    my @args = exists $shapes{$name} ? shaped_arguments( $name, $values ) : @{$values};
    $args[$_] = int $args[$_] for @{ $functions{$name}[1] };
    if ( $name =~ m{\Atwo_node_}xms ) {
        my %net;
        @net{qw(c_air c_mass g_air_out g_air_mass g_mass_out)} = splice @args, 0, 5;
        if ( $name eq 'two_node_step' || $name eq 'two_node_simulate' ) {
            my @state = splice @args, 1, 2;
            splice @args, 1, 0, \@state;
        }
        return ( \%net, @args );
    }
    if ( $name eq 'power_law_fit' ) {
        my ( $dp_len, $q_len ) = splice @args, 0, 2;
        croak 'Malformed fit lengths' if @args != $dp_len + $q_len;
        my @dp = splice @args, 0, $dp_len;
        return ( \@dp, \@args );
    }
    if ( $name eq 'hdd_hourly' || $name eq 'cdd_hourly' ) {
        my $base = shift @args;
        return ( \@args, $base );
    }
    if ( $name eq 'degree_day_sum' ) {
        my @scalars = splice @args, 0, 3;
        croak 'Malformed day pairs' if @args % 2;
        my @days;
        while (@args) { push @days, [ splice @args, 0, 2 ]; }
        return ( \@days, @scalars );
    }
    return @args;
}

sub replay_row {
    my ($line) = @_;
    my @fields = split /\t/xms, $line, -1;
    croak 'Malformed R line' if @fields != 8;
    my ( $marker, $precision, $name, $id, $args, $status, $expected_bits, $field ) = @fields;
    croak 'Malformed R marker or precision'
        if $marker ne 'R' || $precision !~ m{\Af(?:32|64)\z}xms;
    croak "Unknown fixture function $name" if !exists $functions{$name};
    croak 'Malformed status'               if $status !~ m{\A[0-9]+\z}xms;
    my $function
        = $precision eq 'f32'
        ? Math::RiceMath::EnergyBasic->can( $name . '_f32' )
        : $functions{$name}[0];
    my ( $result, $error );
    my @arguments = arguments( $name, decode($args) );
    my $ok        = eval {
        $result = $function->(@arguments);
        1;
    };
    $error = $@ if !$ok;
    my @actual;
    if ($ok) {
        my @values
            = ref $result eq 'HASH'
            ? @{$result}{
              $name eq 'variable_base_fit'     ? qw(base intercept slope r_squared)
            : $name eq 'degree_day_regression' ? qw(intercept slope r_squared)
            :                                    qw(c n r_squared)
            }
            : ref $result eq 'ARRAY' ? @{$result}
            :                          ($result);
        push @values, @{ $arguments[-1] } if $name eq 'stack_flows';
        @values = flatten( \@values );
        @actual = ( 0, bits( \@values ), q{-} );
    }
    else {
        croak "Unexpected exception for $precision $name $id: $error"
            if !ref $error || !$error->isa('Math::RiceMath::EnergyBasic::Error');
        @actual = ( $error->status, q{-}, $error->field || q{-} );
    }
    my @expected = ( 0 + $status, $expected_bits, $field );
    return if join( "\t", @actual ) eq join "\t", @expected;
    return "$precision $name $id: expected @expected; got @actual";
}
1;
__END__
=head1 NAME

Replay - Compare native fixture results with the public Perl binding

=head1 DESCRIPTION

C<fixture_lines> requires RICEMATH_ENERGY_BASIC_RESULTS. C<replay_row> returns
an explanation on a bit, status or detail-field difference. C<function_names>
lists the fixture functions. C<decode>, C<bits> and C<single_bits> convert
little-endian IEEE values; C<arguments> restores public argument shapes.

=cut
