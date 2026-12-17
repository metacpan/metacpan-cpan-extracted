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

# Given the gate Rust run, when replayed through Perl, then every output bit agrees.
# fixture_results calls the Rust core once per fixture row, including f32 rounding.
sub arguments {
    my ( $id, $input ) = @_;
    my @args   = map { unpack q{d>}, pack q{H*}, $_ } split /,/xms, $input;
    my $sample = $id == 4 || $id == 5 || $id == 6 || $id >= 31;

    if ($sample) {
        my $lead = $id == 4 ? 1 : $id == 31 || $id == 32 ? 2 : $id == 33 ? 4 : $id == 34 ? 5 : 3;
        my @head = splice @args, 0, $lead;
        @args = ( [@args], @head );
    }
    return @args;
}

sub replay {
    my @names = qw(sample_l_moments gev_fit_pwm gpd_fit_pwm gev_fit_mle gpd_fit_mle
        gev_log_likelihood gpd_log_likelihood mean_excess gev_return_level gpd_return_level
        gpd_mean_excess gev_return_level_gradient gev_return_level_variance
        gpd_return_level_gradient gpd_return_level_variance gev_pdf gev_ln_pdf gev_cdf gev_sf
        gev_quantile gpd_pdf gpd_ln_pdf gpd_cdf gpd_sf gpd_quantile gev_mean gev_variance
        gpd_mean gpd_variance gev_l_moments gpd_l_moments gpd_profile_log_likelihood
        gpd_shape_profile_interval gev_r_largest_log_likelihood point_process_log_likelihood
        gev_score gev_observed_information gpd_score gpd_observed_information);
    my %exports = map { ( $_ => 1, $_ . q{_f32} => 1 ) } @names[ 4 .. 6, 15 .. 28, 31 .. 38 ];
    is( scalar keys %exports, 50, q{25 functions at both precisions} );
    my $path = $ENV{RICEMATH_EXTREME_RESULTS} // croak q{gate must supply RICEMATH_EXTREME_RESULTS};
    open my $fh, q{<}, $path or croak "Rust results: $!";
    my @lines = <$fh>;
    close $fh or croak "close: $!";
    my %counts;

    while ( my $line = shift @lines ) {
        chomp $line;
        next if $line !~ /\AR\t/xms;
        my ( undef, $precision, $id, $case, $input, $expected, $status, $field ) = split /\t/xms,
            $line;
        my $name = $names[$id] // next;
        $name .= q{_f32} if $precision eq q{f32};
        next             if !$exports{$name};
        my @args = arguments( $id, $input );
        my ( $value, $error );
        {
            local $@ = q{};
            $value = eval { Math::RiceMath::Extreme->can($name)->(@args) };
            $error = $@;
        }
        if ($status) {
            my @classes = qw(Ok InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
            isa_ok( $error, [ q{Math::RiceMath::Extreme::Error::} . $classes[ $status & 255 ] ],
                "$name $case" );
            is( $error->status,   $status, q{C status} );
            is( $error->field,    $field eq q{-}   ? q{}                  : $field, q{C field} );
            is( $error->position, ( $status >> 8 ) ? ( $status >> 8 ) - 1 : undef,  q{C position} );
            ok( length $error->reason, q{C reason} );
            is( "$error", $error->reason, q{stringification} );
            for my $number (qw(expected found index expected_value found_value)) {
                is( $error->$number, undef, q{unset number} );
            }
            next;
        }
        is( $error, q{}, "$name $case succeeds" );
        my @values
            = ref $value eq q{HASH}  ? @{$value}{qw(loc scale shape)}
            : ref $value eq q{ARRAY} ? map { ref $_ eq q{ARRAY} ? @{$_} : $_ } @{$value}
            :                          ($value);
        my @want   = map { unpack q{d>}, pack q{H*}, $_ } split /,/xms, $expected;
        my $format = $precision eq q{f32} ? q{f} : q{d};
        is( [ map { unpack q{H*}, pack $format, $_ } @values ],
            [ map { unpack q{H*}, pack $format, $_ } @want ],
            "$name $case Rust bits"
        );
        $counts{$name}++;
    }
    for my $name ( sort keys %exports ) {
        ok( ( $counts{$name} // 0 ) >= 2, "$name two valid inputs" );
    }

    # Given exports, when POD is inspected, then every name is documented.
    open my $pod, q{<}, ( -d q{perl} ? q{perl/} : q{} ) . q{lib/Math/RiceMath/Extreme.pm}
        or croak $!;
    my $text = do { local $/ = undef; <$pod> };
    close $pod or croak $!;
    for my $name ( sort keys %exports ) { like( $text, qr/\b\Q$name\E\b/xms, "$name POD" ); }
    return;
}
replay();

# Given a missing override, when loading, then the error names both lookup locations.
{
    local $ENV{RICEMATH_EXTREME_LIB} = q{/nonexistent/ricemath-extreme-library};
    is( system(
            $^X,
            q{-I},
            ( -d q{perl} ? q{perl/} : q{} ) . q{lib},
            q{-e},
            q{require Math::RiceMath::Extreme::FFI;}
                . q{eval { Math::RiceMath::Extreme::FFI::library() }; my $e = $@;}
                . q{exit !(ref($e) eq "Math::RiceMath::Extreme::Error::LibraryNotFound"}
                . q{ && "$e" =~ /RICEMATH_EXTREME_LIB=.*repository default=/s)}
        ),
        0,
        q{missing library error}
    );
}
done_testing;

1;
