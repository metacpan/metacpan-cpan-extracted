package Math::RiceMath::PhysStats;
use 5.020;
use strict;
use warnings;
use Carp           qw(croak);
use Exporter       qw(import);
use File::Basename qw(dirname);
use File::Spec;
use Math::RiceMath::PhysStats::Error;
use Math::RiceMath::PhysStats::FFI qw(ffi check);
our $VERSION = 'v0.1.2';
my @TABLE = (
    [qw(asimov_discovery_z s b)],               [qw(asimov_discovery_z_unc s b sigma_b)],
    [qw(asimov_exclusion_z s b)],               [qw(normal_sf z)],
    [qw(normal_cdf z)],                         [qw(z_from_p p)],
    [qw(p_value_from_q q)],                     [qw(p_value_q_tilde q mu_over_sigma)],
    [qw(cls_from_q q q_asimov)],                [qw(expected_cls_limit sigma cl n_sigma)],
    [qw(gross_vitells_p_global q n_ref q_ref)], [qw(trials_factor q n_ref q_ref)],
    [qw(sidak_p_global p_local trials)],        [qw(li_ma_z n_on n_off alpha)],
    [qw(onoff_profile_b n_on n_off tau s)],     [qw(onoff_q n_on n_off tau s)],
    [qw(poisson_pmf n mu)],                     [qw(poisson_cdf n mu)],
    [qw(poisson_sf n mu)],                      [qw(cls_values n s b)],
    [qw(cls_upper_limit n b cl)],               [qw(cls_expected_limits b cl)],
    [qw(discovery_p_value n b)],                [qw(lr_discovery_z n b)],
    [qw(discovery_count b z)],                  [qw(fc_acceptance mu b cl)],
    [qw(fc_interval n b cl step mu_max)],       [qw(upper_limit n cl)],
    [qw(lower_limit n cl)],                     [qw(central_interval n cl)],
);
my %PAIR = map { $_ => 1 } qw(p_value_from_q p_value_q_tilde);

my %COUNT = map { $_ => 1 } qw(n n_on n_off);

# Functions that fill a list of values, and those whose outputs are counts.
my %SHAPE = (
    cls_values          => 3,
    cls_expected_limits => 5,
    discovery_p_value   => 2,
    fc_acceptance       => 2,
    fc_interval         => 2,
    central_interval    => 2,
);
my %UINT = map { $_ => 1 } qw(discovery_count fc_acceptance);

my $DETAIL = 'record(Math::RiceMath::PhysStats::FFI)*';

sub library_names {
    my ($os) = @_;
    return qw(ricemath_phys_stats_capi.dll libricemath_phys_stats_capi.dll) if $os eq 'MSWin32';
    return 'libricemath_phys_stats_capi.dylib'                              if $os eq 'darwin';
    return 'libricemath_phys_stats_capi.so';
}

sub _first_library {
    my @paths = @_;
    my ($path) = grep { defined $_ && !ref $_ && -f $_ } @paths;
    return $path;
}

sub _alien_library {
    my @names = @_;
    return eval {
        require Alien::RiceMath;
        my $path = _first_library( Alien::RiceMath->dynamic_libs );
        $path // _first_library( map { File::Spec->catfile( Alien::RiceMath->dist_dir, $_ ) }
                @names );
    };
}

sub _check_library {
    return eval {
        require FFI::CheckLib;
        _first_library( FFI::CheckLib::find_lib( lib => 'ricemath_phys_stats_capi' ) );
    };
}

sub _system_dirs {
    my ($os)      = @_;
    my @vars      = $os eq 'MSWin32' ? ('PATH') : qw(LD_LIBRARY_PATH DYLD_LIBRARY_PATH);
    my $separator = $os eq 'MSWin32' ? ';'      : ':';
    return (
        (   map {
                grep {length} split /\Q$separator\E/xms, $ENV{$_} // q{}
            } @vars
        ),
        qw(/usr/local/lib /usr/lib /opt/homebrew/lib)
    );
}

sub _library_error {
    my ($given) = @_;
    my $names   = join ', ', library_names($^O);
    return
        'Math::RiceMath::PhysStats::Error::LibraryNotFound'->throw(
              reason => "library not found: $given; expected $names; target/release fallback; "
            . 'set RICEMATH_PHYSSTATS_LIB; download a C archive from '
            . 'https://github.com/ricemath/ricemath-phys-stats/releases' );
}

sub library_path {
    for my $var (qw(RICEMATH_PHYSSTATS_LIB RICEMATH_PHYS_STATS_LIB)) {
        my $path = $ENV{$var};
        next         if !defined $path || !length $path;
        return $path if -f $path;
        return _library_error("$var=$path");
    }
    my @names = library_names($^O);
    my $alien = _first_library( _alien_library(@names) );
    return $alien if defined $alien;
    for my $inc ( grep { !ref } @INC ) {
        my $share
            = _first_library(
            map { File::Spec->catfile( $inc, qw(auto share dist Math-RiceMath-PhysStats), $_ ) }
                @names );
        return $share if defined $share;
    }
    my $checked = _first_library( _check_library() );
    return $checked if defined $checked;
    my $root = File::Spec->catdir( dirname(__FILE__), ('..') x 4 );
    for my $dir ( _system_dirs($^O), File::Spec->catdir( $root, 'target', 'release' ) ) {
        my $path = _first_library( map { File::Spec->catfile( $dir, $_ ) } @names );
        return $path if defined $path;
    }
    return _library_error('RICEMATH_PHYSSTATS_LIB=(unset)');
}

sub _make {
    my ( $name, $suffix, @args ) = @_;
    my $type = $suffix ? 'float' : 'double';
    my $pair = $PAIR{$name};
    my @in   = map { $COUNT{$_} ? 'uint32' : $type } @args;
    my $kind = $UINT{$name} ? 'uint32' : $type;
    my $size = $SHAPE{$name};
    my $out  = $pair ? "$type\[2]" : $size ? "$kind\[$size]" : "$kind*";
    my $call;
    my $want = scalar @args;
    return sub {
        croak "$name$suffix needs $want arguments" if @_ != $want;
        $call ||= ffi()
            ->function( "rm_physstats_$name$suffix" => [ @in, $out, $DETAIL ] => 'sint32' );
        my $detail = Math::RiceMath::PhysStats::FFI->new;
        my $value  = $pair ? [ 0, 0 ] : $size ? [ (0) x $size ] : 0;
        check( $call->call( @_, ref $value ? $value : \$value, $detail ), $detail );
        return $pair ? { p => $value->[0], z => $value->[1] } : $value;
    };
}

our @EXPORT_OK;

## no critic (TestingAndDebugging::ProhibitNoStrict) -- the subs are made from one table
{
    no strict 'refs';
    for my $row (@TABLE) {
        my ( $name, @args ) = @{$row};
        for my $suffix ( q{}, '_f32' ) {
            *{ __PACKAGE__ . "::$name$suffix" } = _make( $name, $suffix, @args );
            push @EXPORT_OK, "$name$suffix";
        }
    }
}
## use critic

1;

__END__

=head1 NAME

Math::RiceMath::PhysStats - Probabilities, significances, and limits for counting experiments

=head1 VERSION

Version v0.1.2.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::PhysStats qw(normal_sf asimov_discovery_z poisson_pmf);
    printf "normal_sf(3) = %.15g\n", normal_sf(3);
    printf "asimov_discovery_z(10, 100) = %.15g\n", asimov_discovery_z(10, 100);
    printf "poisson_pmf(10, 3.2) = %.15g\n", poisson_pmf(10, 3.2);

=head1 DESCRIPTION

This module calculates probabilities, significances, and confidence limits for counting experiments.
It includes Gaussian tails, Poisson probabilities, classical and CLs limits, Feldman-Cousins intervals,
Asimov and observed significances, profile likelihood helpers, on/off statistics, and look-elsewhere corrections.
It calls the verified Rust core through the C<ricemath-phys-stats-capi> C shared library via L<FFI::Platypus>.
The module has no numerical code of its own. The native library loads on the first numerical call.

=head1 INSTALLATION

Use Perl 5.20 or later with double-precision numbers and C<FFI::Platypus> 2.00 or later.
Tests also need C<Test2::V0>. Install the prebuilt C<ricemath-phys-stats-capi> shared library from
L<https://github.com/ricemath/ricemath-phys-stats/releases> in a system library path.
Or set C<RICEMATH_PHYSSTATS_LIB> to its full path. Then install the module:

    cpanm Math::RiceMath::PhysStats

C<RICEMATH_PHYS_STATS_LIB> is a compatibility alias. An explicit path takes priority.
A missing explicit path throws C<Math::RiceMath::PhysStats::Error::LibraryNotFound>.

=head1 EXPORTS

Nothing is exported by default. C<@EXPORT_OK> contains all 60 names below. Import only the functions you need:

    use Math::RiceMath::PhysStats qw(normal_sf normal_sf_f32);

=head1 FUNCTIONS

Arguments are positional. The call forms below also serve as short usage examples.
All inputs are finite unless stated otherwise. Counts C<n>, C<n_on>, and C<n_off> are whole numbers
from 0 to 1,000,000. C<s> is an expected signal count, 0 or more. C<b> is an expected background count.
C<cl> is a confidence level above 0 and below 1. Each section gives further limits.
A domain violation throws C<InvalidInput>. Sections name additional C<NoValue> conditions.
Both are subclasses of C<Math::RiceMath::PhysStats::Error>. Every call can also throw the library errors in L</ERRORS>.
Array references stay references in list context. Significances C<z> are in standard deviations.
Each C<_f32> entry uses the linked function's arguments, limits, return structure, and errors in single precision.

=head2 normal_sf

C<normal_sf(1.96)>. Returns the upper Gaussian tail probability, from 0 to 1. C<z> can be any number except NaN, including infinity.

=head2 normal_sf_f32

C<normal_sf_f32(1.96)>. Single-precision form of L</normal_sf>.

=head2 normal_cdf

C<normal_cdf(1.96)>. Returns the lower Gaussian tail probability, from 0 to 1. C<z> can be any number except NaN, including infinity.

=head2 normal_cdf_f32

C<normal_cdf_f32(1.96)>. Single-precision form of L</normal_cdf>.

=head2 z_from_p

C<z_from_p(0.025)>. Returns the Gaussian significance of p-value C<p>. C<p> must be at least the smallest normal value of the type and below 1.

=head2 z_from_p_f32

C<z_from_p_f32(0.025)>. Single-precision form of L</z_from_p>.

=head2 poisson_pmf

C<poisson_pmf(3, 2.5)>. Returns the probability of exactly C<n> events for expected count C<mu>. C<mu> is from 0 to 10,000,000.

=head2 poisson_pmf_f32

C<poisson_pmf_f32(3, 2.5)>. Single-precision form of L</poisson_pmf>.

=head2 poisson_cdf

C<poisson_cdf(3, 2.5)>. Returns the probability of C<n> events or fewer for expected count C<mu>. C<mu> is from 0 to 10,000,000.

=head2 poisson_cdf_f32

C<poisson_cdf_f32(3, 2.5)>. Single-precision form of L</poisson_cdf>.

=head2 poisson_sf

C<poisson_sf(3, 2.5)>. Returns the probability of at least C<n> events for expected count C<mu>. C<mu> is from 0 to 10,000,000. The result is 1 at C<n = 0>.

=head2 poisson_sf_f32

C<poisson_sf_f32(3, 2.5)>. Single-precision form of L</poisson_sf>.

=head2 upper_limit

C<upper_limit(3, 0.9)>. Returns the classical upper limit of the Poisson mean for count C<n> and confidence level C<cl>. Throws C<NoValue> if the root search encounters NaN or has no finite upper bracket.

=head2 upper_limit_f32

C<upper_limit_f32(3, 0.9)>. Single-precision form of L</upper_limit>.

=head2 lower_limit

C<lower_limit(3, 0.9)>. Returns the classical lower limit of the Poisson mean for C<n> and C<cl>. It is 0 at C<n = 0>. Throws C<NoValue> if the root search encounters NaN or has no finite upper bracket.

=head2 lower_limit_f32

C<lower_limit_f32(3, 0.9)>. Single-precision form of L</lower_limit>.

=head2 central_interval

C<central_interval(3, 0.9)>. Returns an array reference C<[low, high]> of classical Poisson mean limits for C<n> and C<cl>. Throws C<NoValue> if the root search encounters NaN or has no finite upper bracket.

=head2 central_interval_f32

C<central_interval_f32(3, 0.9)>. Single-precision form of L</central_interval>.

=head2 asimov_discovery_z

C<asimov_discovery_z(5.0, 10.0)>. Returns the expected discovery significance for signal C<s> over background C<b>. C<b> must be above 0. Throws C<NoValue> if C<s / b> or the significance is not finite.

=head2 asimov_discovery_z_f32

C<asimov_discovery_z_f32(5.0, 10.0)>. Single-precision form of L</asimov_discovery_z>.

=head2 asimov_discovery_z_unc

C<asimov_discovery_z_unc(5.0, 10.0, 2.0)>. Returns the expected discovery significance for C<s>, C<b>, and background uncertainty C<sigma_b>. C<b> must be above 0. C<sigma_b> is 0 or more. Throws C<NoValue> if C<s / b> or the significance is not finite.

=head2 asimov_discovery_z_unc_f32

C<asimov_discovery_z_unc_f32(5.0, 10.0, 2.0)>. Single-precision form of L</asimov_discovery_z_unc>.

=head2 asimov_exclusion_z

C<asimov_exclusion_z(5.0, 10.0)>. Returns the expected exclusion significance for signal C<s> over background C<b>. C<b> must be above 0. Throws C<NoValue> if C<s / b> or the significance is not finite.

=head2 asimov_exclusion_z_f32

C<asimov_exclusion_z_f32(5.0, 10.0)>. Single-precision form of L</asimov_exclusion_z>.

=head2 discovery_p_value

C<discovery_p_value(15, 10.0)>. Returns an array reference C<[p, z]> for background alone to give at least C<n> events. C<n> must be at least 1. C<b> is above 0, up to 10,000,000. Throws C<NoValue> if C<p> is below the smallest normal value or at least 1.

=head2 discovery_p_value_f32

C<discovery_p_value_f32(15, 10.0)>. Single-precision form of L</discovery_p_value>.

=head2 lr_discovery_z

C<lr_discovery_z(15, 10.0)>. Returns the signed likelihood-ratio significance for C<n> and C<b>. It is negative below background. C<b> is above 0, up to 10,000,000. Throws C<NoValue> if the excess ratio or significance is not finite.

=head2 lr_discovery_z_f32

C<lr_discovery_z_f32(15, 10.0)>. Single-precision form of L</lr_discovery_z>.

=head2 discovery_count

C<discovery_count(10.0, 3.0)>. Returns the smallest integer count that reaches significance C<z> over C<b>. C<b> is above 0, up to 10,000,000. C<z> must be above 0. Throws C<NoValue> if the count would exceed 1,000,000.

=head2 discovery_count_f32

C<discovery_count_f32(10.0, 3.0)>. Single-precision form of L</discovery_count>.

=head2 cls_values

C<cls_values(3, 5.0, 2.0)>. Returns an array reference C<[CLs+b, CLb, CLs]> for C<n>, C<s>, and C<b>. Each value is from 0 to 1. CLs is the first divided by the second. C<b> is from 0 to 10,000,000. Throws C<NoValue> if CLb is below the smallest normal value.

=head2 cls_values_f32

C<cls_values_f32(3, 5.0, 2.0)>. Single-precision form of L</cls_values>.

=head2 cls_upper_limit

C<cls_upper_limit(3, 2.0, 0.95)>. Returns the CLs upper signal limit for C<n>, C<b>, and C<cl>. C<b> is from 0 to 10,000,000. Throws C<NoValue> if the background CDF is below the smallest normal value or the root search fails.

=head2 cls_upper_limit_f32

C<cls_upper_limit_f32(3, 2.0, 0.95)>. Single-precision form of L</cls_upper_limit>.

=head2 cls_expected_limits

C<cls_expected_limits(2.0, 0.95)>. Returns an array reference of five expected CLs signal limits for C<b> and C<cl>. Bands run from -2 to +2 standard deviations, with the median in the middle. C<b> is above 0, up to 10,000,000. Throws C<NoValue> if a quantile count exceeds 1,000,000, the background CDF is below the smallest normal value, or the root search fails.

=head2 cls_expected_limits_f32

C<cls_expected_limits_f32(2.0, 0.95)>. Single-precision form of L</cls_expected_limits>.

=head2 fc_acceptance

C<fc_acceptance(2.0, 1.0, 0.9)>. Returns an array reference C<[low, high]> of accepted integer counts for signal mean C<mu>, C<b>, and C<cl>. Both endpoints are included. C<mu> and C<b> are from 0 to 10,000,000. Their sum must be at most 10,000,000.

=head2 fc_acceptance_f32

C<fc_acceptance_f32(2.0, 1.0, 0.9)>. Single-precision form of L</fc_acceptance>.

=head2 fc_interval

C<fc_interval(3, 1.0, 0.9, 0.01, 15.0)>. Returns an array reference C<[low, high]> of signal values on the Feldman-Cousins grid for C<n>, C<b>, C<cl>, C<step>, and C<mu_max>. C<b> is from 0 to 10,000,000. C<step> must be above 0. C<mu_max> is 0 or more. C<mu_max / step> must be at most 1,000,000. Each scanned signal plus C<b> must be at most 10,000,000. Throws C<NoValue> if no grid point accepts C<n>, or the last point still accepts it.

=head2 fc_interval_f32

C<fc_interval_f32(3, 1.0, 0.9, 0.01, 15.0)>. Single-precision form of L</fc_interval>.

=head2 p_value_from_q

C<p_value_from_q(9.0)>. Returns a hash reference C<{ p => ..., z => ... }> from test statistic C<q>. C<q> is 0 or more.

=head2 p_value_from_q_f32

C<p_value_from_q_f32(9.0)>. Single-precision form of L</p_value_from_q>.

=head2 p_value_q_tilde

C<p_value_q_tilde(9.0, 1.5)>. Returns a hash reference C<{ p => ..., z => ... }> for the one-sided limit statistic with a zero-signal boundary. Arguments are C<q> (0 or more) and C<mu_over_sigma> (tested signal divided by its spread, above 0). Throws C<NoValue> if the significance is not finite.

=head2 p_value_q_tilde_f32

C<p_value_q_tilde_f32(9.0, 1.5)>. Single-precision form of L</p_value_q_tilde>.

=head2 cls_from_q

C<cls_from_q(4.0, 6.0)>. Returns CLs, from 0 to 1, for data statistic C<q> and Asimov statistic C<q_asimov>. Both inputs are 0 or more. Throws C<NoValue> if the denominator is below the smallest normal value or the ratio is not finite.

=head2 cls_from_q_f32

C<cls_from_q_f32(4.0, 6.0)>. Single-precision form of L</cls_from_q>.

=head2 expected_cls_limit

C<expected_cls_limit(1.0, 0.95, 0.0)>. Returns the expected limit in the unit of signal spread C<sigma>, for C<sigma>, C<cl>, and band C<n_sigma>. C<sigma> must be above 0. C<n_sigma> is any finite number; 0 is the median. Throws C<NoValue> if the intermediate p-value is below the smallest normal value or at least 1, or the limit is not finite.

=head2 expected_cls_limit_f32

C<expected_cls_limit_f32(1.0, 0.95, 0.0)>. Single-precision form of L</expected_cls_limit>.

=head2 li_ma_z

C<li_ma_z(30, 100, 0.2)>. Returns the Li-Ma significance for signal-region count C<n_on>, control-region count C<n_off>, and exposure ratio C<alpha> (signal/control). C<alpha> must be above 0. The result is 0 when both counts are 0. Throws C<NoValue> if the significance is not finite.

=head2 li_ma_z_f32

C<li_ma_z_f32(30, 100, 0.2)>. Single-precision form of L</li_ma_z>.

=head2 onoff_profile_b

C<onoff_profile_b(30, 100, 5.0, 8.0)>. Returns the fitted background in the signal region for counts C<n_on>, C<n_off>, exposure ratio C<tau> (control/signal), and fixed signal C<s>. C<tau> must be above 0. Throws C<NoValue> if the result is not finite.

=head2 onoff_profile_b_f32

C<onoff_profile_b_f32(30, 100, 5.0, 8.0)>. Single-precision form of L</onoff_profile_b>.

=head2 onoff_q

C<onoff_q(30, 100, 5.0, 8.0)>. Returns the nonnegative on/off test statistic for C<n_on>, C<n_off>, C<tau> (control/signal exposure), and tested signal C<s>. C<tau> must be above 0. Throws C<NoValue> if the profiled background or statistic is not finite, or a positive count has a nonpositive fitted mean.

=head2 onoff_q_f32

C<onoff_q_f32(30, 100, 5.0, 8.0)>. Single-precision form of L</onoff_q>.

=head2 gross_vitells_p_global

C<gross_vitells_p_global(9.0, 2.0, 1.0)>. Returns the global p-value bound for peak statistic C<q>, expected up-crossings C<n_ref>, and reference level C<q_ref>. All three are 0 or more. The bound is not cut at 1. Throws C<NoValue> if it is not finite.

=head2 gross_vitells_p_global_f32

C<gross_vitells_p_global_f32(9.0, 2.0, 1.0)>. Single-precision form of L</gross_vitells_p_global>.

=head2 trials_factor

C<trials_factor(9.0, 2.0, 1.0)>. Returns the global/local p-value ratio for C<q>, C<n_ref>, and C<q_ref>, as in L</gross_vitells_p_global>. Throws C<NoValue> if the global bound or ratio is not finite, or the local p-value is below the smallest normal value.

=head2 trials_factor_f32

C<trials_factor_f32(9.0, 2.0, 1.0)>. Single-precision form of L</trials_factor>.

=head2 sidak_p_global

C<sidak_p_global(0.01, 5.0)>. Returns the probability that at least one independent trial gives a p-value this small. Arguments are C<p_local> (0 to 1) and C<trials> (at least 1). The result is from 0 to 1.

=head2 sidak_p_global_f32

C<sidak_p_global_f32(0.01, 5.0)>. Single-precision form of L</sidak_p_global>.



=head1 ERRORS

Native errors are subclasses of L<Math::RiceMath::PhysStats::Error>: C<Math::RiceMath::PhysStats::Error::InvalidInput> means an argument is outside its domain. C<Math::RiceMath::PhysStats::Error::NoValue> means valid
arguments have no usable result. C<Math::RiceMath::PhysStats::Error::NullPointer> means the C interface received a null output pointer. C<Math::RiceMath::PhysStats::Error::Panic> means the C interface caught a Rust
panic. The last two indicate internal faults. C<Math::RiceMath::PhysStats::Error::UnknownError> means an unknown C status. C<Math::RiceMath::PhysStats::Error::LibraryNotFound> means discovery failed. Its C<reason> gives
install guidance. It has no native status or detail fields. A wrong argument count dies with plain text instead of an object.

All classes inherit C<new(%fields)>, C<throw(%fields)>, C<message>, and the field accessors below. C<new> constructs an object. C<throw> dies with it. String conversion calls C<message>. The message joins C<kind_name>,
C<field>, and C<reason>. Unset fields return C<undef>. C<status> is the C status code. C<kind> is its low byte. C<kind_name> is its text name, such as C<invalid_input>. C<field> names the bad argument. C<reason> gives
the cause. C<position> counts arguments from zero. It is C<undef> if no argument is named. For a named argument, status is C<kind + 256 * (position + 1)>. C<expected>, C<found>, C<index>, C<expected_value>, and
C<found_value> are optional number fields. They are C<undef> unless the C detail sets their bits. The current core gives text details only. Use C<eval> to catch errors. Save C<$@> at once. Check C<ref> and C<isa> before
using methods.

=head1 NUMBER TYPES AND ACCURACY

Names without C<_f32> use C<double> (Rust C<f64>). C<_f32> rounds each non-count argument to C<float> (Rust C<f32>). Results widen to Perl numbers. This does not restore lost digits. Single precision has about 7 decimal
digits. The smallest normal values are about C<2.2250738585072014e-308> (C<f64>) and C<1.1754943508222875e-38> (C<f32>). Counts C<n>, C<n_on>, and C<n_off> use C<uint32> in both forms. Supply exact whole numbers from 0
to 1,000,000, subject to each function's lower bound. These counts are exact in both float types. The module does not validate Perl values before FFI conversion. Do not give negative or fractional counts. Do not rely on
conversion of strings, references, undefined values, or numbers outside C<uint32> range. There is no string-number API or arbitrary-precision path. The module returns C library values without change. Tests compare them
with Rust results and high-precision references. Perl tests replay every generated row and compare values, codes, and error details. They do not guarantee accuracy for every input. Rust function documentation gives the
limits. Near ranking ties, C<_f32> Feldman-Cousins endpoints can differ by a count or a grid step.

=head1 SEE ALSO

L<Math::RiceMath::PhysStats::Error>, L<Math::RiceMath::PhysStats::FFI>, L<Math::RiceMath>, L<FFI::Platypus>, L<https://github.com/ricemath/ricemath-phys-stats/blob/HEAD/docs/perl.md>, L<https://ricemath.com/>.

=head1 SUPPORT

Report faults at L<https://github.com/ricemath/ricemath-phys-stats/issues>. See L<https://metacpan.org/pod/Math::RiceMath::PhysStats>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option. See L<https://justanyone.com>.

=cut
