package Replay;
use 5.020;
use strict;
use warnings;
use Carp                 qw(croak);
use Exporter             qw(import);
use Math::RiceMath::HtHx ();
our @EXPORT_OK = qw(results_path read_results bits_of call_row);

# Function number (as in the results file) to public sub name.
my @names = qw(
    crossflow_cmax_mixed_effectiveness crossflow_cmin_mixed_effectiveness
    crossflow_both_mixed_effectiveness crossflow_cmax_mixed_ntu crossflow_cmin_mixed_ntu
    crossflow_both_mixed_peak crossflow_both_mixed_ntu crossflow_unmixed_effectiveness
    crossflow_unmixed_effectiveness_approx crossflow_unmixed_ntu counterflow_ntu
    parallel_flow_ntu phase_change_ntu shell_tube_correction_factor shell_tube_max_p
    correction_factor log_mean_temperature_difference counterflow_lmtd parallel_flow_lmtd
    p_and_r mean_temperature_difference ua_from_temperatures shell_tube_effectiveness
    shell_tube_ntu series_counterflow_effectiveness series_counterflow_unit_effectiveness
    series_parallel_effectiveness series_parallel_unit_effectiveness counterflow_effectiveness
    parallel_flow_effectiveness phase_change_effectiveness counterflow_temperatures_at
    parallel_flow_temperatures_at effectiveness rate ntu size_ua
);

# Positions of integer arguments (shell passes, series units) in the public call.
my %integer_at
    = ( 13 => [2], 14 => [1], 22 => [2], 23 => [2], 24 => [2], 25 => [2], 26 => [2], 27 => [2] );

# Functions whose first two file arguments are an arrangement code and shell passes.
my %arranged = map { $_ => 1 } ( 15, 20, 21, 33 .. 36 );

sub function_names { return @names; }

sub results_path {
    my ($value) = @_;
    die
        "RICEMATH_HT_HX_RESULTS is not set; run tools/gate.sh or set it to the fixture results file\n"
        if !defined $value || !length $value;
    die "RICEMATH_HT_HX_RESULTS names no readable file: $value\n" if !-f $value;
    return $value;
}

# Returns ( \@rows, $end ); each row is a hash of the tab-separated R fields.
sub read_results {
    my ($path) = @_;
    open my $fh, '<', $path or die "cannot open $path: $!\n";
    my @lines = <$fh>;
    close $fh or die "cannot close $path: $!\n";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        if ( $line =~ /\AEND\x20(\d+)\z/sx ) { $end = $1; next; }
        my ( $tag, $type, $fn, $at, $args, $expected, $status, $field ) = split /\t/sx, $line, -1;
        die "bad line: $line\n" if ( $tag // q{} ) ne 'R' || !defined $field || defined $end;
        push @rows,
            {
            type     => $type,
            fn       => $fn,
            at       => $at,
            args     => $args,
            expected => $expected,
            status   => $status,
            field    => $field
            };
    }
    return ( \@rows, $end );
}

sub bits_of {
    my ($value) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub _number {
    my ($hex) = @_;
    return unpack 'd<', pack 'Q<', hex $hex;
}

# Returns ( $status, $field, $bits ) of one row called through the public sub.
sub call_row {
    my ($row) = @_;
    my @args  = map { _number($_) } split /,/sx, $row->{args};
    my $fn    = $row->{fn};
    for my $i ( @{ $integer_at{$fn} // [] } ) { $args[$i] = int $args[$i]; }
    if ( $arranged{$fn} ) {
        my ( $code, $passes ) = splice @args, 0, 2;
        unshift @args, [ int $code, int $passes ];
    }
    my $public = $names[$fn] . ( $row->{type} eq 'f32' ? '_f32' : q{} );
    my $result = eval { Math::RiceMath::HtHx->can($public)->(@args) };
    if ( my $error = $@ ) {
        croak $error if !ref $error || !$error->can('status');
        my $field = $error->field;
        return ( $error->status, length $field ? $field : q{-}, q{-} );
    }
    my @values
        = ref $result eq 'ARRAY' ? @{$result}
        : ref $result eq 'HASH'
        && exists $result->{duty} ? @{$result}{qw(duty t_hot_out t_cold_out)}
        : ref $result eq 'HASH'   ? @{$result}{qw(ntu effectiveness)}
        :                           ($result);
    return ( 0, q{-}, join q{,}, map { bits_of($_) } @values );
}
1;
__END__
=head1 NAME

Replay - Test helper that replays the fixture results file through the Perl dist

=cut
