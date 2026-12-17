package Replay;
use strict;
use warnings;
use Carp                    qw(croak);
use Scalar::Util            qw(blessed);
use Math::RiceMath::Extreme ();

# Native function-number order. Each row gives the public name, the number of
# scalars before a trailing sample (undef for scalar calls), and integer positions
# in the public Perl argument list, where the sample occupies position zero.
my @functions = (
    [ q{sample_l_moments},   0, [] ],
    [ q{gev_fit_pwm},        0, [] ],
    [ q{gpd_fit_pwm},        1, [] ],
    [ q{gev_fit_mle},        0, [] ],
    [ q{gpd_fit_mle},        1, [] ],
    [ q{gev_log_likelihood}, 3, [] ],
    [ q{gpd_log_likelihood}, 3, [] ],
    [ q{mean_excess},        1, [] ],
    (   map { [ $_, undef, [] ] }
            qw(gev_return_level gpd_return_level gpd_mean_excess
            gev_return_level_gradient gev_return_level_variance gpd_return_level_gradient
            gpd_return_level_variance gev_pdf gev_ln_pdf gev_cdf gev_sf gev_quantile
            gpd_pdf gpd_ln_pdf gpd_cdf gpd_sf gpd_quantile gev_mean gev_variance
            gpd_mean gpd_variance gev_l_moments gpd_l_moments)
    ),
    [ q{gpd_profile_log_likelihood},   2, [] ],
    [ q{gpd_shape_profile_interval},   2, [] ],
    [ q{gev_r_largest_log_likelihood}, 4, [1] ],
    [ q{point_process_log_likelihood}, 5, [] ],
    (   map { [ $_, 3, [] ] }
            qw(gev_score gev_observed_information gpd_score
            gpd_observed_information)
    ),
    (   map { [ $_, undef, [] ] }
            qw(gev_l_kurtosis gpd_l_kurtosis gev_return_period
            gpd_return_period gev_return_level_interval gpd_return_level_interval)
    ),
    [ q{runs_cluster_count},       2, [2] ],
    [ q{runs_extremal_index},      2, [2] ],
    [ q{intervals_extremal_index}, 1, [] ],
    ( map { [ $_, 1, [1] ] } qw(hill_estimator moment_estimator pickands_estimator) ),
);

sub decode {
    my ($text) = @_;
    return () if $text eq q{};
    my @words = split /,/xms, $text, -1;
    for my $word (@words) {
        croak q{invalid binary64 word} if $word !~ /\A[0-9a-f]{16}\z/xms;
    }
    return map { unpack q{d<}, pack q{Q<}, unpack q{Q>}, pack q{H*}, $_ } @words;
}

sub bits {
    my ($value) = @_;
    return sprintf q{%016x}, unpack q{Q<}, pack q{d<}, $value;
}

sub bits32 {
    my ($value) = @_;
    return sprintf q{%08x}, unpack q{L<}, pack q{f<}, $value;
}

sub arguments {
    my ( $row, $text ) = @_;
    my ( $name, $lead, $integers ) = @{$row};
    my @args = decode($text);
    if ( defined $lead ) {
        croak q{not enough leading arguments} if @args < $lead;
        my @head = splice @args, 0, $lead;
        @args = ( [@args], @head );
    }
    elsif ( $name =~ /\A(?:gev|gpd)_return_level_(?:variance|interval)\z/xms ) {
        my $count = $name =~ /\Agev_/xms ? 4 : 5;
        my @head  = splice @args, 0, $count;
        my @cov   = splice @args, 0, 9;
        @args = ( @head, [ [ @cov[ 0 .. 2 ] ], [ @cov[ 3 .. 5 ] ], [ @cov[ 6 .. 8 ] ] ], @args );
    }
    for my $position ( @{$integers} ) {
        croak q{invalid integer argument}
            if $args[$position] < 0 || int( $args[$position] ) != $args[$position];
        $args[$position] = int $args[$position];
    }
    return @args;
}

sub flatten {
    my ($value) = @_;
    return map { flatten($_) } @{$value} if ref $value eq q{ARRAY};
    if ( ref $value eq q{HASH} ) {
        return @{$value}{ exists $value->{l1} ? qw(l1 l2 l3 t3) : qw(loc scale shape) };
    }
    return ($value);
}

sub actual {
    my ( $row, $precision, $input ) = @_;
    my $name   = $row->[0] . ( $precision eq q{f32} ? q{_f32} : q{} );
    my $public = Math::RiceMath::Extreme->can($name) // croak "missing public sub $name";
    my @args   = arguments( $row, $input );
    my ( $value, $error );
    {
        local $@ = q{};
        $value = eval { $public->(@args) };
        $error = $@;
    }
    if ($error) {
        return ( q{}, $error->status, $error->field || q{-} )
            if blessed($error) && $error->isa(q{Math::RiceMath::Extreme::Error});
        return ( q{}, q{exception}, "$error" );
    }
    return ( join( q{,}, map { bits($_) } flatten($value) ), 0, q{-} );
}

sub difference {
    my ( $report, $text ) = @_;
    push @{ $report->{differences} }, $text if $report->{mismatches} < 10;
    $report->{mismatches}++;
    return;
}

sub replay {
    my ($fh) = @_;
    my $report = { count => 0, errors => 0, mismatches => 0, differences => [], missing => [] };
    my %seen;
    while ( my $line = <$fh> ) {
        chomp $line;
        croak q{row after END} if defined $report->{end};
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) {
            $report->{end} = 0 + $1;
            next;
        }
        my @fields = split /\t/xms, $line, -1;
        croak q{expected eight R fields} if @fields != 8 || $fields[0] ne q{R};
        my ( undef, $precision, $id, $label, $input, $expected, $status, $field ) = @fields;
        croak q{invalid precision}       if $precision ne q{f64} && $precision ne q{f32};
        croak q{invalid function number} if $id     !~ /\A[0-9]+\z/xms || $id >= @functions;
        croak q{invalid status}          if $status !~ /\A[0-9]+\z/xms;
        my @checked = decode($expected);
        my $row     = $functions[$id];
        my @got     = actual( $row, $precision, $input );
        my $want    = join q{/}, $expected, $status, $field;
        my $got     = join q{/}, @got;
        difference( $report, "$label $precision $row->[0]: expected $want; got $got" )
            if $want ne $got;
        $report->{count}++;
        $report->{errors}++ if $status;
        $seen{"$precision:$row->[0]"}++;
    }
    croak q{missing END} if !defined $report->{end};
    for my $precision (qw(f64 f32)) {
        for my $row (@functions) {
            push @{ $report->{missing} }, "$precision:$row->[0]" if !$seen{"$precision:$row->[0]"};
        }
    }
    return $report;
}

1;

__END__

=head1 NAME

Replay - test-only native fixture stream reader and public Perl call adapter

=head1 DESCRIPTION

Replays R records, comparing binary64 words (including promoted f32 results),
status codes and error fields. END and coverage checks are returned to the test.
Only the first ten differences are retained, with the total counted separately.

=cut
