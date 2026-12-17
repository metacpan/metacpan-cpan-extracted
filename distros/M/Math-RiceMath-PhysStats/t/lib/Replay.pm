package Replay;
use 5.020;
use strict;
use warnings;
use autodie                   qw(open close);
use Carp                      qw(croak);
use Scalar::Util              qw(blessed);
use Math::RiceMath::PhysStats ();

# Native function-number order, with independent uint32 argument positions.
my @TABLE = (
    [ 'asimov_discovery_z',     [] ],
    [ 'asimov_discovery_z_unc', [] ],
    [ 'asimov_exclusion_z',     [] ],
    [ 'normal_sf',              [] ],
    [ 'normal_cdf',             [] ],
    [ 'z_from_p',               [] ],
    [ 'p_value_from_q',         [] ],
    [ 'p_value_q_tilde',        [] ],
    [ 'cls_from_q',             [] ],
    [ 'expected_cls_limit',     [] ],
    [ 'gross_vitells_p_global', [] ],
    [ 'trials_factor',          [] ],
    [ 'sidak_p_global',         [] ],
    [ 'li_ma_z',                [ 0, 1 ] ],
    [ 'onoff_profile_b',        [ 0, 1 ] ],
    [ 'onoff_q',                [ 0, 1 ] ],
    [ 'poisson_pmf',            [0] ],
    [ 'poisson_cdf',            [0] ],
    [ 'poisson_sf',             [0] ],
    [ 'cls_values',             [0] ],
    [ 'cls_upper_limit',        [0] ],
    [ 'cls_expected_limits',    [] ],
    [ 'discovery_p_value',      [0] ],
    [ 'lr_discovery_z',         [0] ],
    [ 'discovery_count',        [] ],
    [ 'fc_acceptance',          [] ],
    [ 'fc_interval',            [0] ],
    [ 'upper_limit',            [0] ],
    [ 'lower_limit',            [0] ],
    [ 'central_interval',       [0] ],
);
my %FUNCTIONS;
for my $entry (@TABLE) {
    my ( $name, $positions ) = @{$entry};
    $FUNCTIONS{$name} = {
        integers => $positions,
        f64      => Math::RiceMath::PhysStats->can($name),
        f32      => Math::RiceMath::PhysStats->can("${name}_f32"),
    };
}

sub function_names {
    return map { $_->[0] } @TABLE;
}

sub number_bits {
    my ( $value, $precision ) = @_;
    return sprintf '%08x',  unpack 'L<', pack 'f<', $value if $precision eq 'f32';
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub decode_numbers {
    my ($text) = @_;
    return () if $text eq q{-};
    my @words = split /,/xms, $text, -1;
    for my $word (@words) {
        croak "Invalid native bits: $word" if $word !~ /\A[0-9a-f]{16}\z/xms;
    }
    return map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $_ } @words;
}

sub decode_line {
    my ($line)  = @_;
    my @columns = split /\t/xms, $line, -1;
    croak "Invalid R column count: $line" if @columns != 8;
    my ( $tag, $precision, $id, $label, $args, $bits, $status, $field ) = @columns;
    croak "Invalid record: $line"         if $tag ne 'R';
    croak "Invalid precision: $precision" if $precision ne 'f64' && $precision ne 'f32';
    croak "Invalid function ID: $id"
        if $id !~ /\A(?:0|[1-9][0-9]*)\z/xms || $id >= @TABLE;
    croak "Invalid status: $status" if $status !~ /\A(?:0|[1-9][0-9]*)\z/xms;
    my $name = $TABLE[$id][0];
    my @args = decode_numbers($args);

    for my $position ( @{ $FUNCTIONS{$name}{integers} } ) {
        my $value = $args[$position];
        croak "Invalid uint32 argument in $label"
            if !defined $value || $value < 0 || $value >= 2**32 || int($value) != $value;
        $args[$position] = int $value;
    }
    my @values = decode_numbers($bits);
    return {
        precision => $precision,
        name      => $name,
        label     => $label,
        args      => \@args,
        bits      => $bits,
        values    => \@values,
        status    => $status,
        field     => $field,
    };
}

sub load_rows {
    my $path = $ENV{RICEMATH_PHYS_STATS_RESULTS};
    croak 'RICEMATH_PHYS_STATS_RESULTS must name the native fixture_results.tsv' if !$path;
    open my $fh, '<', $path;
    my @lines = <$fh>;
    close $fh;
    chomp @lines;
    my $end = pop @lines;
    my ($count) = defined $end ? $end =~ /\AEND[ ]([0-9]+)\z/xms : ();
    croak 'Missing final END count' if !defined $count;
    return ( [ map { decode_line($_) } @lines ], $count );
}

sub compare_call {
    my ($row) = @_;
    my ( $status, $field, $bits ) = ( 0, q{-}, q{-} );
    my @values;
    my $ok = eval {
        my $function = $FUNCTIONS{ $row->{name} }{ $row->{precision} };
        my $result   = $function->( @{ $row->{args} } );
        @values
            = ref $result eq 'HASH'  ? @{$result}{qw(p z)}
            : ref $result eq 'ARRAY' ? @{$result}
            :                          ($result);
        $bits = join q{,}, map { number_bits( $_, 'f64' ) } @values;
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::PhysStats::Error');
        $status = $error->status;
        $field  = $error->field || q{-};
    }
    my $expected = join q{/}, @{$row}{qw(status field bits)};
    my $actual   = join q{/}, $status, $field, $bits;
    return "$row->{precision} $row->{name} $row->{label}: expected $expected; got $actual"
        if $actual ne $expected;

    # Widened f32 comparison above retains all bits; also check the single-precision words.
    if ( $row->{precision} eq 'f32' && !$status ) {
        my @got  = map { number_bits( $_, 'f32' ) } @values;
        my @want = map { number_bits( $_, 'f32' ) } @{ $row->{values} };
        return "$row->{name} $row->{label}: f32 words differ" if "@got" ne "@want";
    }
    return;
}

1;

__END__

=head1 NAME

Replay - Decode and compare the native fixture stream through the public Perl API

=head1 DESCRIPTION

The gate supplies C<RICEMATH_PHYS_STATS_RESULTS>. C<load_rows> validates its
R records and final END count. C<function_names> lists the independent dispatch
table. C<compare_call> returns a difference or undef. C<decode_line>,
C<decode_numbers> and C<number_bits> handle the native stream encoding.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0.

=cut
