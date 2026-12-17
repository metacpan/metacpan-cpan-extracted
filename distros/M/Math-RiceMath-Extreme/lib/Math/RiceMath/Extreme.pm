package Math::RiceMath::Extreme;

use strict;
use warnings;
use Exporter 'import';
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::Extreme::FFI;

our $VERSION = 'v0.1.2';

# Discovery is separate from FFI initialization so importing needs no native library.
sub library_names {
    my ($platform) = @_;
    $platform //= $^O;
    return qw(ricemath_extreme_capi.dll libricemath_extreme_capi.dll)
        if $platform eq q{MSWin32};
    return q{libricemath_extreme_capi.dylib} if $platform eq q{darwin};
    return q{libricemath_extreme_capi.so};
}

sub scan_library {
    my @dirs = @_;
    for my $dir (@dirs) {
        next if !defined $dir || ref $dir || !length $dir;
        for my $name ( library_names() ) {
            my $path = File::Spec->catfile( $dir, $name );
            return File::Spec->rel2abs($path) if -f $path;
        }
    }
    return;
}

sub alien_library {

    local $@ = q{};
    my @paths = eval { require Alien::RiceMath; Alien::RiceMath->dynamic_libs() };
    for my $path (@paths) { return $path if defined $path && -f $path; }
    my $dir = eval { Alien::RiceMath->dist_dir() };
    return if !defined $dir;
    return scan_library( File::Spec->catdir( $dir, q{lib} ), $dir );
}

sub check_library {
    local $@ = q{};
    my $path = eval {
        require FFI::CheckLib;
        FFI::CheckLib::find_lib( lib => q{ricemath_extreme_capi} );
    };
    return $path if defined $path && -f $path;
    return;
}

sub system_dirs {
    my $variable
        = $^O eq q{MSWin32} ? q{PATH}
        : $^O eq q{darwin}  ? q{DYLD_LIBRARY_PATH}
        :                     q{LD_LIBRARY_PATH};
    my $separator = $^O eq q{MSWin32} ? q{;} : q{:};
    return (
        split( /\Q$separator\E/xms, $ENV{$variable} // q{} ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib)
    );
}

sub repo_dirs {
    my $root = dirname( dirname( dirname( dirname( dirname(__FILE__) ) ) ) );
    return File::Spec->catdir( $root, qw(target release) );
}

sub missing_library {
    my ($override) = @_;
    Math::RiceMath::Extreme::Error::LibraryNotFound->throw(
              reason => q{C library not found: RICEMATH_EXTREME_LIB=}
            . ( $override // q{unset} )
            . q{; platform filenames=}
            . join( q{, }, library_names() )
            . q{; repository default=}
            . join( q{, }, repo_dirs() )
            . q{; prebuilt archives: https://github.com/ricemath/ricemath-extreme/releases} );
    return;
}

sub find_library {
    my $override = $ENV{RICEMATH_EXTREME_LIB};
    if ( defined $override && length $override ) {
        return File::Spec->rel2abs($override) if -f $override;
        return missing_library($override);
    }
    my $path = alien_library();
    return $path if defined $path;
    $path
        = scan_library(
        map { ref $_ ? () : File::Spec->catdir( $_, qw(auto share dist Math-RiceMath-Extreme) ) }
            @INC );
    return $path if defined $path;
    $path = check_library();
    return $path if defined $path;
    $path = scan_library( system_dirs(), repo_dirs() );
    return $path if defined $path;
    return missing_library($override);
}

our @EXPORT_OK;
my @functions = (
    [ q{gev_pdf},            q{rm_extreme_gev_pdf},            [qw(x loc scale shape)],    q{1} ],
    [ q{gev_ln_pdf},         q{rm_extreme_gev_ln_pdf},         [qw(x loc scale shape)],    q{1} ],
    [ q{gev_cdf},            q{rm_extreme_gev_cdf},            [qw(x loc scale shape)],    q{1} ],
    [ q{gev_sf},             q{rm_extreme_gev_sf},             [qw(x loc scale shape)],    q{1} ],
    [ q{gev_quantile},       q{rm_extreme_gev_quantile},       [qw(p loc scale shape)],    q{1} ],
    [ q{gpd_pdf},            q{rm_extreme_gpd_pdf},            [qw(x loc scale shape)],    q{1} ],
    [ q{gpd_ln_pdf},         q{rm_extreme_gpd_ln_pdf},         [qw(x loc scale shape)],    q{1} ],
    [ q{gpd_cdf},            q{rm_extreme_gpd_cdf},            [qw(x loc scale shape)],    q{1} ],
    [ q{gpd_sf},             q{rm_extreme_gpd_sf},             [qw(x loc scale shape)],    q{1} ],
    [ q{gpd_quantile},       q{rm_extreme_gpd_quantile},       [qw(p loc scale shape)],    q{1} ],
    [ q{gev_log_likelihood}, q{rm_extreme_gev_log_likelihood}, [qw(data loc scale shape)], q{1} ],
    [   q{gpd_log_likelihood},            q{rm_extreme_gpd_log_likelihood},
        [qw(data threshold scale shape)], q{1}
    ],
    [   q{gev_r_largest_log_likelihood}, q{rm_extreme_gev_r_largest_log_likelihood},
        [qw(data r loc scale shape)],    q{1}
    ],
    [   q{point_process_log_likelihood},             q{rm_extreme_point_process_log_likelihood},
        [qw(data threshold blocks loc scale shape)], q{1}
    ],
    [ q{gev_score}, q{rm_extreme_gev_score}, [qw(data loc scale shape)], q{3} ],
    [   q{gev_observed_information}, q{rm_extreme_gev_observed_information},
        [qw(data loc scale shape)],  q{9}
    ],
    [ q{gpd_score}, q{rm_extreme_gpd_score}, [qw(data threshold scale shape)], q{2} ],
    [   q{gpd_observed_information},      q{rm_extreme_gpd_observed_information},
        [qw(data threshold scale shape)], q{4}
    ],
    [ q{gpd_fit_mle}, q{rm_extreme_gpd_fit_mle}, [qw(data threshold)], q{params} ],
    [   q{gpd_profile_log_likelihood}, q{rm_extreme_gpd_profile_log_likelihood},
        [qw(data threshold shape)],    q{2}
    ],
    [   q{gpd_shape_profile_interval}, q{rm_extreme_gpd_shape_profile_interval},
        [qw(data threshold critical)], q{2}
    ],
    [ q{gev_mean},         q{rm_extreme_gev_mean},     [qw(loc scale shape)],        q{1} ],
    [ q{gev_variance},     q{rm_extreme_gev_variance}, [qw(loc scale shape)],        q{1} ],
    [ q{gpd_mean},         q{rm_extreme_gpd_mean},     [qw(loc scale shape)],        q{1} ],
    [ q{gpd_variance},     q{rm_extreme_gpd_variance}, [qw(loc scale shape)],        q{1} ],
    [ q{gev_l_moments},    undef,                      [qw(loc scale shape)],        q{lmoments} ],
    [ q{gpd_l_moments},    undef,                      [qw(loc scale shape)],        q{lmoments} ],
    [ q{gev_l_kurtosis},   undef,                      [qw(shape)],                  q{1} ],
    [ q{gpd_l_kurtosis},   undef,                      [qw(shape)],                  q{1} ],
    [ q{gev_return_level}, undef,                      [qw(period loc scale shape)], q{1} ],
    [ q{gpd_return_level},          undef, [qw(period rate threshold scale shape)],  q{1} ],
    [ q{gev_return_level_gradient}, undef, [qw(period loc scale shape)],             q{gradient} ],
    [ q{gev_return_level_variance}, undef, [qw(period loc scale shape cov)],         q{1} ],
    [ q{gpd_return_level_gradient}, undef, [qw(period rate threshold scale shape)],  q{gradient} ],
    [ q{gpd_return_level_variance}, undef, [qw(period rate threshold scale shape cov)],   q{1} ],
    [ q{gev_return_period},         undef, [qw(level loc scale shape)],                   q{1} ],
    [ q{gpd_return_period},         undef, [qw(level rate threshold scale shape)],        q{1} ],
    [ q{gev_return_level_interval}, undef, [qw(period loc scale shape cov z)],            q{2} ],
    [ q{gpd_return_level_interval}, undef, [qw(period rate threshold scale shape cov z)], q{2} ],
    [ q{sample_l_moments},          undef, [qw(data)],                        q{lmoments} ],
    [ q{gev_fit_pwm},               undef, [qw(data)],                        q{params} ],
    [ q{gpd_fit_pwm},               undef, [qw(data threshold)],              q{params} ],
    [ q{gev_fit_mle},               undef, [qw(data)],                        q{params} ],
    [ q{runs_cluster_count},        undef, [qw(data threshold run)],          q{count} ],
    [ q{runs_extremal_index},       undef, [qw(data threshold run)],          q{1} ],
    [ q{intervals_extremal_index},  undef, [qw(data threshold)],              q{1} ],
    [ q{mean_excess},               undef, [qw(data threshold)],              q{1} ],
    [ q{gpd_mean_excess},           undef, [qw(level threshold scale shape)], q{1} ],
    [ q{hill_estimator},            undef, [qw(data k)],                      q{1} ],
    [ q{moment_estimator},          undef, [qw(data k)],                      q{1} ],
    [ q{pickands_estimator},        undef, [qw(data k)],                      q{1} ],
);

for my $row (@functions) {
    my ( $name, $c_name, $args, $output ) = @{$row};
    $c_name //= q{rm_extreme_} . $name;
    for my $single ( 0, 1 ) {
        my $suffix = $single ? q{_f32} : q{};
        my $public = $name . $suffix;
        push @EXPORT_OK, $public;
        no strict q{refs};    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Named exports.
        my $bound;
        *{$public} = sub {
            $bound ||= Math::RiceMath::Extreme::FFI::binding( $c_name . $suffix,
                $args, $output, $single );
            return $bound->(@_);
        };
    }
}

1;

__END__

=head1 NAME

Math::RiceMath::Extreme - extreme value distributions, fits, return levels and tail statistics

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::Extreme qw(gev_quantile gev_cdf gpd_quantile);
    printf "GEV level: %.6f\n", gev_quantile(0.99, 10, 2, 0.1);
    printf "GEV probability: %.6f\n", gev_cdf(12, 10, 2, 0.1);
    printf "GPD median: %.6f\n", gpd_quantile(0.5, 0, 1, 0);

The output is:

  GEV level: 21.681952
  GEV probability: 0.680081
  GPD median: 0.693147

=head1 DESCRIPTION

This module calculates extreme value statistics for rare high values. It provides generalized extreme value (GEV) distributions for block maxima. It provides generalized Pareto (GPD) distributions for threshold exceedances. It also provides fits, moments, return levels, likelihoods and tail estimators. It calls the verified Rust core through the C<ricemath-extreme-capi> C shared library. The bridge uses L<FFI::Platypus>. Get prebuilt libraries from L<https://github.com/ricemath/ricemath-extreme/releases>. Set C<RICEMATH_EXTREME_LIB> to the full path of the shared library when needed.

=head1 INSTALLATION

Use Perl 5.20 or newer and FFI::Platypus 2.00 or newer. Install the prebuilt C<ricemath-extreme-capi> shared library from L<https://github.com/ricemath/ricemath-extreme/releases>. Set C<RICEMATH_EXTREME_LIB> to its full path, or install it in a system library path. Then install the Perl module:

  cpanm Math::RiceMath::Extreme

For a source checkout, build the C library with C<cargo build --release -p ricemath-extreme-capi>. The tests also need L<Test2::V0>.

=head1 EXPORTS

Nothing is exported by default. C<@EXPORT_OK> contains every function listed below, including each C<_f32> form. Import the names that you need:

  use Math::RiceMath::Extreme qw(gev_cdf gpd_quantile_f32);

=head1 FUNCTIONS

Arguments follow the Rust order. C<data> is an array reference of finite numbers. All scalar curve inputs must be finite. C<scale> must be above zero. Data, location, threshold, scale and levels use the same unit. The module does no unit conversion. C<shape> uses the Coles convention: positive values give a heavy upper tail. Shape zero gives Gumbel for GEV and exponential for GPD. The open support requires C<1 + shape * (x - loc) / scale E<gt> 0>. GPD also requires C<x E<gt>= loc>. The CDF and survival function take their boundary values outside the support. Densities are zero there. Log densities throw C<NoValue> there.

Each entry inherits the input and error rules in this section and L</ERRORS>. Bad domains throw C<InvalidInput>. A nonfinite computed result throws C<NoValue>. A valid domain can still have no finite value, as described below. C<_f32> forms use the same call order, domains, result structure and errors. Their floating-point inputs and results use single precision. Counts stay integers. Each precision form has its own heading and example. Examples assume that the named function has been imported.

=head2 gev_pdf / gev_pdf_f32

Tells you how tightly the probability packs near a value. Use it to draw the curve. Call: C<gev_pdf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The density, in 1 / (data unit). It is 0 beyond the end of the curve. Errors: An input is not finite, or C<scale> is 0 or below. It also fails when the result is too large for the number type. Example: Example: C<printf "%.6f\n", gev_pdf(12, 10, 2, 0.1);> Single precision call: C<gev_pdf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_pdf_f32(12, 10, 2, 0.1);>.

=head2 gev_ln_pdf / gev_ln_pdf_f32

Gives the natural logarithm of the density at a value. Use it when you add up the scores of many values. Call: C<gev_ln_pdf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The natural log of the density in inverse data units. Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<x> is outside the range of the curve, because the density is 0 there. Example: Example: C<printf "%.6f\n", gev_ln_pdf(12, 10, 2, 0.1);> Single precision call: C<gev_ln_pdf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_ln_pdf_f32(12, 10, 2, 0.1);>.

=head2 gev_cdf / gev_cdf_f32

Tells you the chance that a block maximum is at most a value. Use it to find how likely a level is. Call: C<gev_cdf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). A probability from 0 to 1. Errors: An input is not finite, or C<scale> is 0 or below. Example: Example: C<printf "%.6f\n", gev_cdf(12, 10, 2, 0.1);> Single precision call: C<gev_cdf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_cdf_f32(12, 10, 2, 0.1);>.

=head2 gev_sf / gev_sf_f32

Tells you the chance that a block maximum is above a value. Use it to find how likely a flood is to pass a level. Call: C<gev_sf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). A probability from 0 to 1. Errors: An input is not finite, or C<scale> is 0 or below. Example: Example: C<printf "%.6f\n", gev_sf(12, 10, 2, 0.1);> Single precision call: C<gev_sf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_sf_f32(12, 10, 2, 0.1);>.

=head2 gev_quantile / gev_quantile_f32

Tells you which value has a given cumulative probability. Use it to go from a chance back to a level. Call: C<gev_quantile(p, loc, scale, shape)>. Inputs: C<p>: the cumulative probability; From 0 to 1, with 0 and 1 allowed. C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The value (data unit) that a block maximum stays below with probability C<p>. Errors: C<p> is not from 0 to 1, or another input is not finite, or C<scale> is 0 or below. It also fails when the curve has no end at that C<p>: C<p> of 0 with a shape of 0 or below, and C<p> of 1 with a shape of 0 or above. Example: Example: C<printf "%.6f\n", gev_quantile(0.9, 10, 2, 0.1);> Single precision call: C<gev_quantile_f32(p, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_quantile_f32(0.9, 10, 2, 0.1);>.

=head2 gpd_pdf / gpd_pdf_f32

Tells you how tightly the probability packs near a value above the threshold. Use it to draw the curve. Call: C<gpd_pdf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The density, in 1 / (data unit). It is 0 below C<loc> and beyond the top limit. Errors: An input is not finite, or C<scale> is 0 or below. Example: Example: C<printf "%.6f\n", gpd_pdf(12, 10, 2, 0.1);> Single precision call: C<gpd_pdf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_pdf_f32(12, 10, 2, 0.1);>.

=head2 gpd_ln_pdf / gpd_ln_pdf_f32

Gives the natural logarithm of the density at a value. Use it when you add up the scores of many values. Call: C<gpd_ln_pdf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The natural log of the density in inverse data units. Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<x> is outside the range of the curve, because the density is 0 there. Example: Example: C<printf "%.6f\n", gpd_ln_pdf(12, 10, 2, 0.1);> Single precision call: C<gpd_ln_pdf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_ln_pdf_f32(12, 10, 2, 0.1);>.

=head2 gpd_cdf / gpd_cdf_f32

Tells you the chance that a value above the threshold is at most C<x>. Use it to find how likely a level is. Call: C<gpd_cdf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). A probability from 0 to 1. It is 0 below C<loc> and 1 beyond the top limit. Errors: An input is not finite, or C<scale> is 0 or below. Example: Example: C<printf "%.6f\n", gpd_cdf(12, 10, 2, 0.1);> Single precision call: C<gpd_cdf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_cdf_f32(12, 10, 2, 0.1);>.

=head2 gpd_sf / gpd_sf_f32

Tells you the chance that a value above the threshold is also above C<x>. Use it to find how likely an excess is. Call: C<gpd_sf(x, loc, scale, shape)>. Inputs: C<x>: the value to look at; Finite. C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). A probability from 0 to 1. It is 1 below C<loc> and 0 beyond the top limit. Errors: An input is not finite, or C<scale> is 0 or below. Example: Example: C<printf "%.6f\n", gpd_sf(12, 10, 2, 0.1);> Single precision call: C<gpd_sf_f32(x, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_sf_f32(12, 10, 2, 0.1);>.

=head2 gpd_quantile / gpd_quantile_f32

Tells you which value has a given cumulative probability. Use it to go from a chance back to a level. Call: C<gpd_quantile(p, loc, scale, shape)>. Inputs: C<p>: the cumulative probability; From 0 to 1, with 0 and 1 allowed. C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The value (data unit) that an excess stays below with probability C<p>. Errors: C<p> is not from 0 to 1, or another input is not finite, or C<scale> is 0 or below. It also fails when C<p> is 1 and the curve has no top limit (shape of 0 or above). Example: Example: C<printf "%.6f\n", gpd_quantile(0.9, 10, 2, 0.1);> Single precision call: C<gpd_quantile_f32(p, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_quantile_f32(0.9, 10, 2, 0.1);>.

=head2 gev_log_likelihood / gev_log_likelihood_f32

Scores how well a GEV curve fits your block maxima. A higher score is a better fit. Call: C<gev_log_likelihood(data, loc, scale, shape)>. Inputs: C<data>: your block maxima, in any order; At least 1 value, all finite. C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The sum of log densities in the chosen data unit. Errors: C<data> is empty or has a value that is not finite, or a curve number is not valid. It also fails when a value is outside the range of the curve. Example: Example: C<printf "%.6f\n", gev_log_likelihood([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 10, 2, 0.1);> Single precision call: C<gev_log_likelihood_f32(data, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_log_likelihood_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 10, 2, 0.1);>.

=head2 gpd_log_likelihood / gpd_log_likelihood_f32

Scores how well a GPD curve fits your values above a threshold. A higher score is a better fit. Call: C<gpd_log_likelihood(data, threshold, scale, shape)>. Inputs: C<data>: your values, in any order; At least 1 value, all finite and all inside the range of the curve. C<threshold>: the high value that you chose; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The sum of log densities in the chosen data unit. Errors: C<data> is empty or has a value that is not finite, or a curve number is not valid. It also fails when a value is below the threshold or beyond the top limit of the curve. Example: Example: C<printf "%.6f\n", gpd_log_likelihood([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 2, 0.1);> Single precision call: C<gpd_log_likelihood_f32(data, threshold, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_log_likelihood_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 2, 0.1);>.

=head2 gev_r_largest_log_likelihood / gev_r_largest_log_likelihood_f32

Scores how well a GEV curve fits the r largest values of each block. Call: C<gev_r_largest_log_likelihood(data, r, loc, scale, shape)>. Inputs: Use a positive integer r. Data length must be a nonzero multiple of r. Each block is in descending order. Values must be inside the GEV support. Outside support gives C<NoValue>. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", gev_r_largest_log_likelihood([9.0, 8.1, 10.2, 9.6, 11.5, 10.9, 13.8, 12.4], 2, 10, 2, 0.1);> Single precision call: C<gev_r_largest_log_likelihood_f32(data, r, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_r_largest_log_likelihood_f32([9.0, 8.1, 10.2, 9.6, 11.5, 10.9, 13.8, 12.4], 2, 10, 2, 0.1);>.

=head2 point_process_log_likelihood / point_process_log_likelihood_f32

Scores how well a curve fits the points above a threshold, with their number in each block. Call: C<point_process_log_likelihood(data, threshold, blocks, loc, scale, shape)>. Inputs: All numeric inputs must be finite. Data may be empty. Each value must exceed threshold. C<blocks> must be positive. Threshold and data must be in the GEV support; otherwise C<NoValue> is thrown. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", point_process_log_likelihood([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5, 10, 10, 2, 0.1);> Single precision call: C<point_process_log_likelihood_f32(data, threshold, blocks, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", point_process_log_likelihood_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5, 10, 10, 2, 0.1);>.

=head2 gev_score / gev_score_f32

Gives the slope of the GEV log-likelihood for each of the three numbers. Call: C<gev_score(data, loc, scale, shape)>. Inputs: Use at least one finite observation, in any order, inside the GEV support. Outside support gives C<NoValue>. The array holds derivatives in (loc, scale, shape) order. Returns an array ref [loc, scale, shape]. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gev_score([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 10, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gev_score_f32(data, loc, scale, shape)>. Single precision example: C<my $r = gev_score_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 10, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 gev_observed_information / gev_observed_information_f32

Gives how sharply the GEV log-likelihood bends at a fit. Call: C<gev_observed_information(data, loc, scale, shape)>. Inputs: Use the same domains as L<gev_score|/gev_score / gev_score_f32>. Returns rows in (loc, scale, shape) order. This is negative log-likelihood curvature. Invert it before using it as a covariance. Returns an array ref 3 by 3 rows. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gev_observed_information([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 10, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$_} for @{$r};> Single precision call: C<gev_observed_information_f32(data, loc, scale, shape)>. Single precision example: C<my $r = gev_observed_information_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 10, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$_} for @{$r};>.

=head2 gpd_score / gpd_score_f32

Gives the slope of the GPD log-likelihood for scale and shape. Call: C<gpd_score(data, threshold, scale, shape)>. Inputs: Use at least one finite observation, in any order, inside the GPD support. Outside support gives C<NoValue>. The array holds derivatives in (scale, shape) order. Returns an array ref [scale, shape]. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gpd_score([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gpd_score_f32(data, threshold, scale, shape)>. Single precision example: C<my $r = gpd_score_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 gpd_observed_information / gpd_observed_information_f32

Gives how sharply the GPD log-likelihood bends at a fit. Call: C<gpd_observed_information(data, threshold, scale, shape)>. Inputs: Use the same domains as L<gpd_score|/gpd_score / gpd_score_f32>. Returns rows in (scale, shape) order. This is negative log-likelihood curvature. It has no rate entry. Invert it before using it as a covariance. Returns an array ref 2 by 2 rows. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gpd_observed_information([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$_} for @{$r};> Single precision call: C<gpd_observed_information_f32(data, threshold, scale, shape)>. Single precision example: C<my $r = gpd_observed_information_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$_} for @{$r};>.

=head2 gpd_fit_mle / gpd_fit_mle_f32

Finds the GPD curve that gets the best likelihood score on the values above a threshold. Call: C<gpd_fit_mle(data, threshold)>. Inputs: C<data>: your values, in any order; At least 3 values, all finite and all at least the threshold, not all equal. C<threshold>: the high value that you chose; Finite. Returns a hash ref with the keys C<loc>, C<scale> and C<shape> (numbers). The fitted C<loc> (equal to the threshold), C<scale> and C<shape>. Errors: C<threshold> is not finite, C<data> has fewer than 3 values or has a value that is not finite, or a value is below the threshold. It also fails when all values are equal, or when the search does not converge. Example: Example: C<my $r = gpd_fit_mle([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};> Single precision call: C<gpd_fit_mle_f32(data, threshold)>. Single precision example: C<my $r = gpd_fit_mle_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};>.

=head2 gpd_profile_log_likelihood / gpd_profile_log_likelihood_f32

Gives the best scale and the log-likelihood for one fixed shape. Call: C<gpd_profile_log_likelihood(data, threshold, shape)>. Inputs: Use the data and threshold domains of L<gpd_fit_mle|/gpd_fit_mle / gpd_fit_mle_f32>. C<shape> must be finite. A shape at or below -1 gives C<NoValue>. Constant data, an unusable start or overflow gives C<NoValue>. A failed Newton search gives C<NoConvergence>. Returns [fitted scale, profile log-likelihood]. Returns an array ref [scale, log_likelihood]. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gpd_profile_log_likelihood([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gpd_profile_log_likelihood_f32(data, threshold, shape)>. Single precision example: C<my $r = gpd_profile_log_likelihood_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 gpd_shape_profile_interval / gpd_shape_profile_interval_f32

Gives a range for the shape from the profile log-likelihood. Call: C<gpd_shape_profile_interval(data, threshold, critical)>. Inputs: Use the data and threshold domains of L<gpd_fit_mle|/gpd_fit_mle / gpd_fit_mle_f32>. C<critical> must be finite and positive. Returns shape endpoints with likelihood-ratio deviance critical. Constant data, an unavailable fit or a missing crossing gives C<NoValue>. A failed solve gives C<NoConvergence>. Returns an array ref [lower, upper]. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gpd_shape_profile_interval([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 0.5); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gpd_shape_profile_interval_f32(data, threshold, critical)>. Single precision example: C<my $r = gpd_shape_profile_interval_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5, 0.5); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 gev_mean / gev_mean_f32

Tells you the average value of a GEV curve. Use it to see where the block maxima sit on average. Call: C<gev_mean(loc, scale, shape)>. Inputs: C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite, below 1. Returns a number (Perl float). The mean (data unit). Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<shape> is 1 or above, because the mean is then infinite. Example: Example: C<printf "%.6f\n", gev_mean(10, 2, 0.1);> Single precision call: C<gev_mean_f32(loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_mean_f32(10, 2, 0.1);>.

=head2 gev_variance / gev_variance_f32

Tells you how much a GEV curve spreads. A large variance means that block maxima differ a lot from year to year. Call: C<gev_variance(loc, scale, shape)>. Inputs: C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite, below 1/2. Returns a number (Perl float). The variance (data unit squared). Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<shape> is 1/2 or above, because the variance is then infinite. Example: Example: C<printf "%.6f\n", gev_variance(10, 2, 0.1);> Single precision call: C<gev_variance_f32(loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_variance_f32(10, 2, 0.1);>.

=head2 gpd_mean / gpd_mean_f32

Tells you the average value of a GPD curve. Use it to see the typical size of values above the threshold. Call: C<gpd_mean(loc, scale, shape)>. Inputs: C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite, below 1. Returns a number (Perl float). The mean (data unit). Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<shape> is 1 or above, because the mean is then infinite. Example: Example: C<printf "%.6f\n", gpd_mean(10, 2, 0.1);> Single precision call: C<gpd_mean_f32(loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_mean_f32(10, 2, 0.1);>.

=head2 gpd_variance / gpd_variance_f32

Tells you how much a GPD curve spreads. A large variance means that the excesses differ a lot from each other. Call: C<gpd_variance(loc, scale, shape)>. Inputs: C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite, below 1/2. Returns a number (Perl float). The variance (data unit squared). Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<shape> is 1/2 or above, because the variance is then infinite. Example: Example: C<printf "%.6f\n", gpd_variance(10, 2, 0.1);> Single precision call: C<gpd_variance_f32(loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_variance_f32(10, 2, 0.1);>.

=head2 gev_l_moments / gev_l_moments_f32

Tells you the L-moments of a GEV curve. Use it to compare a curve with the L-moments of your data. Call: C<gev_l_moments(loc, scale, shape)>. Inputs: C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite, below 1. Returns a hash ref with the keys C<l1>, C<l2>, C<l3> and C<t3> (numbers). The four L-moment fields, in data units except C<t3>. Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<shape> is 1 or above, because the L-moments are then infinite. Example: Example: C<my $r = gev_l_moments(10, 2, 0.1); printf "l1=%.6f l2=%.6f l3=%.6f t3=%.6f\n", @{$r}{qw(l1 l2 l3 t3)};> Single precision call: C<gev_l_moments_f32(loc, scale, shape)>. Single precision example: C<my $r = gev_l_moments_f32(10, 2, 0.1); printf "l1=%.6f l2=%.6f l3=%.6f t3=%.6f\n", @{$r}{qw(l1 l2 l3 t3)};>.

=head2 gpd_l_moments / gpd_l_moments_f32

Tells you the L-moments of a GPD curve. Use it to compare a curve with the L-moments of your data. Call: C<gpd_l_moments(loc, scale, shape)>. Inputs: C<loc>: the threshold; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite, below 1. Returns a hash ref with the keys C<l1>, C<l2>, C<l3> and C<t3> (numbers). The four L-moment fields, in data units except C<t3>. Errors: An input is not finite, or C<scale> is 0 or below. It also fails when C<shape> is 1 or above, because the L-moments are then infinite. Example: Example: C<my $r = gpd_l_moments(10, 2, 0.1); printf "l1=%.6f l2=%.6f l3=%.6f t3=%.6f\n", @{$r}{qw(l1 l2 l3 t3)};> Single precision call: C<gpd_l_moments_f32(loc, scale, shape)>. Single precision example: C<my $r = gpd_l_moments_f32(10, 2, 0.1); printf "l1=%.6f l2=%.6f l3=%.6f t3=%.6f\n", @{$r}{qw(l1 l2 l3 t3)};>.

=head2 gev_l_kurtosis / gev_l_kurtosis_f32

Gives the L-kurtosis of a GEV curve for a shape. Call: C<gev_l_kurtosis(shape)>. Inputs: All numeric inputs must be finite. C<shape> must be below 1; otherwise C<NoValue> is thrown. Returns the dimensionless ratio of the fourth to the second L-moment. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", gev_l_kurtosis(0.1);> Single precision call: C<gev_l_kurtosis_f32(shape)>. Single precision example: C<printf "%.6f\n", gev_l_kurtosis_f32(0.1);>.

=head2 gpd_l_kurtosis / gpd_l_kurtosis_f32

Gives the L-kurtosis of a GPD curve for a shape. Call: C<gpd_l_kurtosis(shape)>. Inputs: All numeric inputs must be finite. C<shape> must be below 1; otherwise C<NoValue> is thrown. Returns the dimensionless ratio of the fourth to the second L-moment. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", gpd_l_kurtosis(0.1);> Single precision call: C<gpd_l_kurtosis_f32(shape)>. Single precision example: C<printf "%.6f\n", gpd_l_kurtosis_f32(0.1);>.

=head2 gev_return_level / gev_return_level_f32

Tells you how high a level is that a block maximum passes once in a given number of blocks. Use it for questions such as "the 100-year flood". Call: C<gev_return_level(period, loc, scale, shape)>. Inputs: C<period>: finite, above 1; a count of blocks. C<loc>: where the curve sits; Finite. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The return level (data unit). Errors: C<period> is not finite or is 1 or below, or a curve number is not valid. It also fails when the result is too large for the number type. Example: Example: C<printf "%.6f\n", gev_return_level(100, 10, 2, 0.1);> Single precision call: C<gev_return_level_f32(period, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_return_level_f32(100, 10, 2, 0.1);>.

=head2 gpd_return_level / gpd_return_level_f32

Tells you how high a level is that your data pass once in a given number of observations. Use it when you work with values above a threshold. Call: C<gpd_return_level(period, rate, threshold, scale, shape)>. Inputs: C<period>: finite, above 0; a count of observations. C<rate>: the share of observations above the threshold; Finite, above 0, at most 1. C<threshold>: finite; in data units. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite. Returns a number (Perl float). The return level (data unit). Errors: An input is not valid. It also fails when C<period> times C<rate> is below 1, because the level would be below the threshold. Example: Example: C<printf "%.6f\n", gpd_return_level(100, 0.1, 5, 2, 0.1);> Single precision call: C<gpd_return_level_f32(period, rate, threshold, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_return_level_f32(100, 0.1, 5, 2, 0.1);>.

=head2 gev_return_level_gradient / gev_return_level_gradient_f32

Gives how the return level changes when each GEV number changes. Call: C<gev_return_level_gradient(period, loc, scale, shape)>. Inputs: Use the domains of L<gev_return_level|/gev_return_level / gev_return_level_f32>. Returns three derivatives in (loc, scale, shape) order. Returns an array ref of 3 numbers. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gev_return_level_gradient(100, 10, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gev_return_level_gradient_f32(period, loc, scale, shape)>. Single precision example: C<my $r = gev_return_level_gradient_f32(100, 10, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 gev_return_level_variance / gev_return_level_variance_f32

Gives the variance of the return level from the covariance of the fit. Call: C<gev_return_level_variance(period, loc, scale, shape, cov)>. Inputs: Use the domains of L<gev_return_level|/gev_return_level / gev_return_level_f32>. C<cov> is a finite symmetric 3 by 3 array reference in (loc, scale, shape) order. Returns delta-method variance in squared data units. A negative result gives C<NoValue>. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", gev_return_level_variance(100, 10, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]]);> Single precision call: C<gev_return_level_variance_f32(period, loc, scale, shape, cov)>. Single precision example: C<printf "%.6f\n", gev_return_level_variance_f32(100, 10, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]]);>.

=head2 gpd_return_level_gradient / gpd_return_level_gradient_f32

Gives how the GPD return level changes when each number changes. Call: C<gpd_return_level_gradient(period, rate, threshold, scale, shape)>. Inputs: Use the domains of L<gpd_return_level|/gpd_return_level / gpd_return_level_f32>. Returns three derivatives in (rate, scale, shape) order. Returns an array ref of 3 numbers. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gpd_return_level_gradient(100, 0.1, 5, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gpd_return_level_gradient_f32(period, rate, threshold, scale, shape)>. Single precision example: C<my $r = gpd_return_level_gradient_f32(100, 0.1, 5, 2, 0.1); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 gpd_return_level_variance / gpd_return_level_variance_f32

Gives the variance of the GPD return level from the covariance of the fit. Call: C<gpd_return_level_variance(period, rate, threshold, scale, shape, cov)>. Inputs: Use the domains of L<gpd_return_level|/gpd_return_level / gpd_return_level_f32>. C<cov> is a finite symmetric 3 by 3 array reference in (rate, scale, shape) order. Returns delta-method variance in squared data units. A negative result gives C<NoValue>. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", gpd_return_level_variance(100, 0.1, 5, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]]);> Single precision call: C<gpd_return_level_variance_f32(period, rate, threshold, scale, shape, cov)>. Single precision example: C<printf "%.6f\n", gpd_return_level_variance_f32(100, 0.1, 5, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]]);>.

=head2 gev_return_period / gev_return_period_f32

Gives the return period of a level. Call: C<gev_return_period(level, loc, scale, shape)>. Inputs: All numeric inputs must be finite. Returns the period in blocks. At or above an upper support end, or on overflow, throws C<NoValue>. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", gev_return_period(16, 10, 2, 0.1);> Single precision call: C<gev_return_period_f32(level, loc, scale, shape)>. Single precision example: C<printf "%.6f\n", gev_return_period_f32(16, 10, 2, 0.1);>.

=head2 gpd_return_period / gpd_return_period_f32

Gives the return period of a level in a GPD model. Call: C<gpd_return_period(level, rate, threshold, scale, shape)>. Inputs: All numeric inputs must be finite. C<rate> must be in (0, 1]. Level must be at least threshold. Returns the period in observations. At or above the upper support end, or on overflow, throws C<NoValue>. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", gpd_return_period(16, 0.1, 5, 2, 0.1);> Single precision call: C<gpd_return_period_f32(level, rate, threshold, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_return_period_f32(16, 0.1, 5, 2, 0.1);>.

=head2 gev_return_level_interval / gev_return_level_interval_f32

Gives a range for the return level. Call: C<gev_return_level_interval(period, loc, scale, shape, cov, z)>. Inputs: Use the domains of L<gev_return_level_variance|/gev_return_level_variance / gev_return_level_variance_f32>. C<z> must be finite and positive. Returns [lower, upper] in data units. The normal interval is level plus or minus z times the standard error. Returns an array ref [lower, upper]. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gev_return_level_interval(100, 10, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]], 1.96); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gev_return_level_interval_f32(period, loc, scale, shape, cov, z)>. Single precision example: C<my $r = gev_return_level_interval_f32(100, 10, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]], 1.96); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 gpd_return_level_interval / gpd_return_level_interval_f32

Gives a range for the GPD return level. Call: C<gpd_return_level_interval(period, rate, threshold, scale, shape, cov, z)>. Inputs: Use the domains of L<gpd_return_level_variance|/gpd_return_level_variance / gpd_return_level_variance_f32>. C<z> must be finite and positive. Returns [lower, upper] in data units. The normal interval is level plus or minus z times the standard error. Returns an array ref [lower, upper]. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<my $r = gpd_return_level_interval(100, 0.1, 5, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]], 1.96); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};> Single precision call: C<gpd_return_level_interval_f32(period, rate, threshold, scale, shape, cov, z)>. Single precision example: C<my $r = gpd_return_level_interval_f32(100, 0.1, 5, 2, 0.1, [[0.04,0,0],[0,0.02,0],[0,0,0.001]], 1.96); printf "%s\n", join q{ }, map { sprintf '%.6f', $_ } @{$r};>.

=head2 sample_l_moments / sample_l_moments_f32

Tells you the L-moments of your own data. Use it as a first look at a sample, before you fit a curve. Call: C<sample_l_moments(data)>. Inputs: C<data>: your sample, in ascending order; At least 3 values, all finite. Returns a hash ref with the keys C<l1>, C<l2>, C<l3> and C<t3> (numbers). The four L-moment fields. Errors: C<data> has fewer than 3 values, has a value that is not finite, or is not in ascending order. It also fails when all values are equal. Example: Example: C<my $r = sample_l_moments([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9]); printf "l1=%.6f l2=%.6f l3=%.6f t3=%.6f\n", @{$r}{qw(l1 l2 l3 t3)};> Single precision call: C<sample_l_moments_f32(data)>. Single precision example: C<my $r = sample_l_moments_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9]); printf "l1=%.6f l2=%.6f l3=%.6f t3=%.6f\n", @{$r}{qw(l1 l2 l3 t3)};>.

=head2 gev_fit_pwm / gev_fit_pwm_f32

Finds the GEV curve that suits your block maxima. It is quick and stable, and it works well for small samples. Call: C<gev_fit_pwm(data)>. Inputs: C<data>: your block maxima, in ascending order; At least 3 values, all finite. Returns a hash ref with the keys C<loc>, C<scale> and C<shape> (numbers). The fitted C<loc>, C<scale> and C<shape>. Errors: C<data> has fewer than 3 values, has a value that is not finite, or is not in ascending order. It also fails when the spread of the data is 0, or when the fit has no solution. Example: Example: C<my $r = gev_fit_pwm([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9]); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};> Single precision call: C<gev_fit_pwm_f32(data)>. Single precision example: C<my $r = gev_fit_pwm_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9]); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};>.

=head2 gpd_fit_pwm / gpd_fit_pwm_f32

Finds the GPD curve that suits the values above a threshold. It is quick and stable. Call: C<gpd_fit_pwm(data, threshold)>. Inputs: C<data>: your values, in ascending order; At least 3 values, all finite and all at least the threshold. C<threshold>: the high value that you chose; Finite. Returns a hash ref with the keys C<loc>, C<scale> and C<shape> (numbers). The fitted C<loc> (equal to the threshold), C<scale> and C<shape>. Errors: C<threshold> is not finite, C<data> has fewer than 3 values, has a value that is not finite or is not in ascending order, or a value is below the threshold. It also fails when the spread of the excesses is 0, or when the fitted shape is 1 or above. Example: Example: C<my $r = gpd_fit_pwm([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};> Single precision call: C<gpd_fit_pwm_f32(data, threshold)>. Single precision example: C<my $r = gpd_fit_pwm_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};>.

=head2 gev_fit_mle / gev_fit_mle_f32

Finds the GEV curve that gets the best likelihood score on your block maxima. Use it when you have enough data and want the best fit. Call: C<gev_fit_mle(data)>. Inputs: C<data>: your block maxima, in any order; At least 3 values, all finite, not all equal. Returns a hash ref with the keys C<loc>, C<scale> and C<shape> (numbers). The fitted C<loc>, C<scale> and C<shape>. Errors: C<data> has fewer than 3 values or has a value that is not finite. It also fails when all values are equal, or when the search does not converge. Example: Example: C<my $r = gev_fit_mle([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9]); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};> Single precision call: C<gev_fit_mle_f32(data)>. Single precision example: C<my $r = gev_fit_mle_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9]); printf "loc=%.6f scale=%.6f shape=%.6f\n", @{$r}{qw(loc scale shape)};>.

=head2 runs_cluster_count / runs_cluster_count_f32

Counts the clusters of values above a threshold. Call: C<runs_cluster_count(data, threshold, run)>. Inputs: Use at least two observations in time order. C<run> is an integer at least 1. A cluster starts after at least run non-exceedances. No exceedances gives zero. Returns a non-negative integer. Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<print runs_cluster_count([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5, 2), "\n";> Single precision call: C<runs_cluster_count_f32(data, threshold, run)>. Single precision example: C<print runs_cluster_count_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5, 2), "\n";>.

=head2 runs_extremal_index / runs_extremal_index_f32

Estimates how much extreme values come in groups. Call: C<runs_extremal_index(data, threshold, run)>. Inputs: Use the domains of L<runs_cluster_count|/runs_cluster_count / runs_cluster_count_f32>. Returns clusters divided by exceedances. No exceedances gives C<NoValue>. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", runs_extremal_index([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5, 2);> Single precision call: C<runs_extremal_index_f32(data, threshold, run)>. Single precision example: C<printf "%.6f\n", runs_extremal_index_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5, 2);>.

=head2 intervals_extremal_index / intervals_extremal_index_f32

Estimates how much extreme values come in groups, from the gaps between them. Call: C<intervals_extremal_index(data, threshold)>. Inputs: Use at least two observations in time order. Returns an estimate from the gaps between exceedances, capped at 1. Fewer than two exceedances or a zero denominator gives C<NoValue>. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", intervals_extremal_index([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5);> Single precision call: C<intervals_extremal_index_f32(data, threshold)>. Single precision example: C<printf "%.6f\n", intervals_extremal_index_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 5);>.

=head2 mean_excess / mean_excess_f32

Tells you the average distance of your values above a threshold. Try it with several thresholds to see where the tail starts. Call: C<mean_excess(data, threshold)>. Inputs: C<data>: your values, in any order; At least 1 value, all finite. C<threshold>: finite; in data units. Returns a number (Perl float). The average excess (data unit). Errors: C<data> is empty or has a value that is not finite, or C<threshold> is not finite. It also fails when no value is above the threshold. Example: Example: C<printf "%.6f\n", mean_excess([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5);> Single precision call: C<mean_excess_f32(data, threshold)>. Single precision example: C<printf "%.6f\n", mean_excess_f32([5.4, 5.9, 6.3, 7.0, 7.8, 9.1, 11.0, 14.2], 5);>.

=head2 gpd_mean_excess / gpd_mean_excess_f32

Tells you the average distance above a level for a GPD curve. Compare it with C<mean_excess> of your data to check the fit. Call: C<gpd_mean_excess(level, threshold, scale, shape)>. Inputs: C<level>: finite, at least the threshold; in data units. C<threshold>: finite; in data units. C<scale>: how wide the curve is; Finite, above 0. C<shape>: how heavy the tail is; Finite, below 1. Returns a number (Perl float). The average excess (data unit). Errors: An input is not finite, C<scale> is 0 or below, or C<level> is below C<threshold>. It also fails when C<shape> is 1 or above, or when the curve has no values above C<level>. Example: Example: C<printf "%.6f\n", gpd_mean_excess(16, 5, 2, 0.1);> Single precision call: C<gpd_mean_excess_f32(level, threshold, scale, shape)>. Single precision example: C<printf "%.6f\n", gpd_mean_excess_f32(16, 5, 2, 0.1);>.

=head2 hill_estimator / hill_estimator_f32

Estimates the tail shape from the k largest values. Call: C<hill_estimator(data, k)>. Inputs: Use ascending data and an integer C<1 E<lt>= k E<lt> data length>. The tail threshold must be positive; otherwise C<NoValue> is thrown. Returns a dimensionless tail index. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", hill_estimator([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 3);> Single precision call: C<hill_estimator_f32(data, k)>. Single precision example: C<printf "%.6f\n", hill_estimator_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 3);>.

=head2 moment_estimator / moment_estimator_f32

Estimates the tail shape from the k largest values, also for a short tail. Call: C<moment_estimator(data, k)>. Inputs: Use ascending data and an integer C<1 E<lt>= k E<lt> data length>. A nonpositive tail threshold or degenerate log moments gives C<NoValue>. Returns a dimensionless tail index. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", moment_estimator([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 3);> Single precision call: C<moment_estimator_f32(data, k)>. Single precision example: C<printf "%.6f\n", moment_estimator_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 3);>.

=head2 pickands_estimator / pickands_estimator_f32

Estimates the tail shape from three order values. Call: C<pickands_estimator(data, k)>. Inputs: Use ascending data, an integer C<k E<gt>= 1>, and C<4*k E<lt>= data length>. Adjacent rank gaps must be positive; otherwise C<NoValue> is thrown. Returns a dimensionless tail index. Returns a number (Perl float). Errors: Bad inputs throw C<InvalidInput>. See the domains above. Example: Example: C<printf "%.6f\n", pickands_estimator([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 2);> Single precision call: C<pickands_estimator_f32(data, k)>. Single precision example: C<printf "%.6f\n", pickands_estimator_f32([8.1, 9.0, 9.6, 10.2, 10.9, 11.5, 12.4, 13.8, 15.9], 2);>.

=head1 ERRORS

A nonzero C status throws an object below C<Math::RiceMath::Extreme::Error>. Catch the object with C<eval>. Test its class with C<< $error->isa(...) >>. The object prints as its reason. L<Math::RiceMath::Extreme::Error> supplies C<throw> to raise an object and C<from_detail> to decode a C detail record.

All class names below have the prefix C<Math::RiceMath::Extreme::Error::>:

C<InvalidInput>: An input is not finite or fails a domain, length or ordering check.

C<NoValue>: Inputs are valid but no finite result exists. Examples include infinite moments, a log density outside support, a degenerate sample, or overflow.

C<NoConvergence>: A fit or profile search does not converge.

C<NullPointer>: A required C pointer is null. Normal Perl calls supply their own output storage.

C<Panic>: The C boundary caught a Rust panic.

C<UnknownError>: The C error kind is not recognized.

C<Ok>: The success kind. Successful public calls return values and do not throw it. The detail decoder can construct this class for a zero code.

C<LibraryNotFound>: The shared library is missing. C<reason> names the override, platform filenames, repository default and prebuilt release URL. Other C detail fields are unset.

Read fields with methods of the same name: C<status> is the complete numeric code; C<kind> is its low byte; C<kind_name> is its text name. C<field> names the core input. C<reason> gives the cause. C<position> is the zero-based C argument position, or C<undef> if none is named. C<expected>, C<found>, C<index>, C<expected_value> and C<found_value> hold optional C details. An unset detail returns C<undef>. Each call owns its result and error storage.

Wrong argument counts, a non-array C<data>, and a C<cov> that is not a 3 by 3 array reference cause plain Perl exceptions before the C call.

A nonempty C<RICEMATH_EXTREME_LIB> selects one file. A missing override fails immediately. Otherwise discovery checks optional Alien::RiceMath, installed share directories, optional FFI::CheckLib, system paths and the repository release directory, in that order. No optional discovery module is required. Windows uses C<.dll>, macOS uses C<.dylib>, and other systems use C<.so>.

=head1 NUMBER TYPES AND ACCURACY

The double precision functions pass Perl numbers to C<double>. The C<_f32> functions convert inputs to C<float> and return Perl numbers. C<data> is an array reference of numbers. A count result is an integer. C<r>, C<run> and C<k> are nonnegative integer counts passed as C<size_t>. The wrapper does not add an exact-integer or numeric-string validation layer. FFI::Platypus performs the C conversions. Use numeric values in the stated domains.

The module calls the same Rust code as the other bindings and returns the same bits. The validation report compares 27 functions with independent reference values. It uses mpmath at 60 digits, plus scipy and numpy for part of the rows. The largest measured error is 65.6 for C<gev_fit_mle> in f32. The unit is machine epsilon times a condition scale that depends on the function. These measured results are not bounds for every input. See L<https://github.com/ricemath/ricemath-extreme/blob/HEAD/docs/validation-report.json>.

=head1 SEE ALSO

L<Math::RiceMath::Extreme::Error>, L<Math::RiceMath::Extreme::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-extreme/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report faults or ask questions at L<https://github.com/ricemath/ricemath-extreme/issues>. Read the CPAN documentation at L<https://metacpan.org/pod/Math::RiceMath::Extreme>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See the license text in the distribution. L<https://justanyone.com> is the author's home page.

=cut
