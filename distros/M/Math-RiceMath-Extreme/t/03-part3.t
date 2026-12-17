package main;
use strict;
use warnings;
use Test2::V0;
use FindBin                 qw($Bin);
use Carp                    qw(croak);
use Math::RiceMath::Extreme ();

# Given a standalone tarball, when no native results exist, then replay is skipped.
my $repository = -e "$Bin/../../.git";
if ( !$repository && !defined $ENV{RICEMATH_EXTREME_RESULTS} ) {
    plan skip_all => q{repository checkout required for native fixture results};
}

my @names = qw(sample_l_moments gev_fit_pwm gpd_fit_pwm gev_fit_mle gpd_fit_mle
    gev_log_likelihood gpd_log_likelihood mean_excess gev_return_level gpd_return_level
    gpd_mean_excess gev_return_level_gradient gev_return_level_variance
    gpd_return_level_gradient gpd_return_level_variance gev_pdf gev_ln_pdf gev_cdf gev_sf
    gev_quantile gpd_pdf gpd_ln_pdf gpd_cdf gpd_sf gpd_quantile gev_mean gev_variance
    gpd_mean gpd_variance gev_l_moments gpd_l_moments gpd_profile_log_likelihood
    gpd_shape_profile_interval gev_r_largest_log_likelihood point_process_log_likelihood
    gev_score gev_observed_information gpd_score gpd_observed_information
    gev_l_kurtosis gpd_l_kurtosis gev_return_period gpd_return_period
    gev_return_level_interval gpd_return_level_interval runs_cluster_count
    runs_extremal_index intervals_extremal_index hill_estimator moment_estimator pickands_estimator);
my @ids    = ( 0 .. 3, 7 .. 14, 29, 30, 39 .. 50 );
my %wanted = map { $_ => 1 } @ids;

# Given the row, when loaded, then all 26 functions and their f32 twins exist.
for my $id (@ids) {
    for my $suffix ( q{}, q{_f32} ) {
        ok( Math::RiceMath::Extreme->can( $names[$id] . $suffix ), "$names[$id]$suffix exists" );
    }
}

sub arguments {
    my ( $id, $input ) = @_;
    my @args = map { unpack q{d>}, pack q{H*}, $_ } split /,/xms, $input;
    if ( $id <= 3 || $id == 7 || $id >= 45 ) {
        my $lead = $id == 2 || $id == 7 || $id >= 47 ? 1 : $id >= 45 ? 2 : 0;
        my @head = splice @args, 0, $lead;
        return ( [@args], @head );
    }
    if ( $id == 12 || $id == 14 || $id == 43 || $id == 44 ) {
        my $lead = $id == 12 || $id == 43 ? 4 : 5;
        my @head = splice @args, 0, $lead;
        my @cov  = splice @args, 0, 9;
        return ( @head, [ [ @cov[ 0 .. 2 ] ], [ @cov[ 3 .. 5 ] ], [ @cov[ 6 .. 8 ] ] ], @args );
    }
    return @args;
}

sub error_detail {
    my ( $error, $status, $field, $label ) = @_;
    my @classes = qw(Ok InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
    isa_ok( $error, [ q{Math::RiceMath::Extreme::Error::} . $classes[ $status & 255 ] ], $label );
    is( $error->status,   $status, q{C status} );
    is( $error->field,    $field eq q{-}   ? q{}                  : $field, q{C field} );
    is( $error->position, ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef,  q{C position} );
    ok( length $error->reason, q{C reason} );
    is( "$error", $error->reason, q{stringification} );

    for my $number (qw(expected found index expected_value found_value)) {
        is( $error->$number, undef, q{unset C detail number} );
    }
    return;
}

sub replay {

    # Given one Rust core run (fixture_results), when Perl replays it, then bits agree.
    # f32 results are compared through pack 'f'; no expected value is hand-written.
    my $path = $ENV{RICEMATH_EXTREME_RESULTS} // croak q{gate must supply RICEMATH_EXTREME_RESULTS};
    open my $fh, q{<}, $path or croak $!;
    my ( %counts, %errors );
    my @lines = <$fh>;
    close $fh or croak $!;
    while ( my $line = shift @lines ) {
        chomp $line;
        next if $line !~ /\AR\t/xms;
        my ( undef, $precision, $id, $case, $input, $expected, $status, $field ) = split /\t/xms,
            $line;
        next if !$wanted{$id};
        my $name = $names[$id] . ( $precision eq q{f32} ? q{_f32} : q{} );
        my @args = arguments( $id, $input );
        my ( $value, $error );
        {
            local $@ = q{};
            $value = eval { Math::RiceMath::Extreme->can($name)->(@args) };
            $error = $@;
        }
        if ($status) {
            error_detail( $error, $status, $field, "$name $case" );
            $errors{$id}++;
            next;
        }
        is( $error, q{}, "$name $case succeeds" );
        my @values
            = ref $value eq q{HASH}
            ? @{$value}{ exists $value->{l1} ? qw(l1 l2 l3 t3) : qw(loc scale shape) }
            : ref $value eq q{ARRAY} ? @{$value}
            :                          ($value);
        my @want   = map { unpack q{d>}, pack q{H*}, $_ } split /,/xms, $expected;
        my $format = $precision eq q{f32} ? q{f} : q{d};
        is( [ map { unpack q{H*}, pack $format, $_ } @values ],
            [ map { unpack q{H*}, pack $format, $_ } @want ],
            "$name $case Rust bits"
        );
        $counts{$name}++;
    }
    for my $id (@ids) {
        for my $suffix ( q{}, q{_f32} ) {
            ok( ( $counts{ $names[$id] . $suffix } // 0 ) >= 2,
                "$names[$id]$suffix two valid inputs"
            );
        }
    }

    # Given invalid inputs in each module, when called, then C details reach the exception.
    for my $id ( 0, 1, 3, 7, 8, 29 ) { ok( $errors{$id}, "$names[$id] module error covered" ); }
    return;
}
replay();

# Given exports, when POD is inspected, then every name occurs in the POD body.
open my $pod, q{<}, ( -d q{perl} ? q{perl/} : q{} ) . q{lib/Math/RiceMath/Extreme.pm} or croak $!;
my $text = do { local $/ = undef; <$pod> };
close $pod or croak $!;
$text = ( split /__END__/xms, $text, 2 )[1];
for my $name (@Math::RiceMath::Extreme::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\b/xms, "$name POD" );
}
done_testing;
1;
