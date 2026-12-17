#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::OptimSmall;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Carp    qw(croak);

# Given a bare CPAN tester, when no C library is installed, then native tests skip.
plan( skip_all => 'native C library is not installed' )
    if !-e "$Bin/../../.git"
    && !defined $ENV{RICEMATH_OPTIMSMALL_LIB}
    && !defined $ENV{RICEMATH_OPTIM_SMALL_LIB}
    && !eval { Math::RiceMath::OptimSmall::FFI::find_library(); };

# Given two inputs per precision, when each function runs, then the Rust core bits agree.
# The bits in __DATA__ were recorded from one run of direct Rust core calls (both precisions).
sub arguments {
    my ( $name, $z, $single ) = @_;
    my $round = sub { return $single ? unpack( 'f', pack 'f', $_[0] ) : $_[0]; };
    my $quad  = sub {
        my $a = $round->( $_[0][0] - $z );
        my $b = $round->( $_[0][1] + $z );
        return $round->( $round->( $a * $a ) + $round->( $b * $b ) );
    };
    my $res
        = sub { $_[1][0] = $round->( $_[0][0] - $z ); $_[1][1] = $round->( 2 * $_[1][0] ); return; };
    my $jac  = sub { $_[1][0] = 1; $_[1][1] = 2; return; };
    my $cov  = [ 4 * $z, $z, $z, 9 * $z ];
    my %work = (
        nelder_mead => 15,
        powell      => 10,
        lm          => 16,
        lm_robust   => 21,
    );
    my $lm  = [ $res, $jac, [0], 2, undef, [ (0) x $work{lm} ] ];
    my $box = [ [ -5 * $z, -5 * $z ], [ 5 * $z, 5 * $z ] ];
    return {
        covariance          => [ [ 1, 0, 0, 1, 1, 1 ], 3, 2, $z, [ (0) x 4 ], [ (0) x 6 ] ],
        covariance_unscaled => [ [ $z, 0, 0, $z, $z, $z ], 3, 2, [ (0) x 4 ], [ (0) x 6 ] ],
        standard_errors     => [ $cov, 2, [ 0, 0 ] ],
        correlation         => [ $cov, 2, [ (0) x 4 ] ],
        lm_work_len         => [ 3,    $z ],
        lm_robust_work_len  => [ 3,    $z ],
        nelder_mead_work_len         => [$z],
        powell_work_len              => [$z],
        levenberg_marquardt          => $lm,
        levenberg_marquardt_weighted =>
            [ $res, $jac, [ 1, 2 ], [0], 2, undef, [ (0) x $work{lm} ] ],
        levenberg_marquardt_fd     => [ $res, [0], 2, undef, [ (0) x $work{lm} ] ],
        levenberg_marquardt_robust =>
            [ $res, $jac, 2, $z, [0], 2, undef, [ (0) x $work{lm_robust} ] ],
        nelder_mead         => [ $quad, [ 0, 0 ], undef, [ (0) x $work{nelder_mead} ] ],
        nelder_mead_bounded => [ $quad, [ 0, 0 ], @{$box}, undef, [ (0) x $work{nelder_mead} ] ],
        powell              => [ $quad, [ 0, 0 ], undef, [ (0) x $work{powell} ] ],
        powell_bounded      => [ $quad, [ 0, 0 ], @{$box}, undef, [ (0) x $work{powell} ] ],
    }->{$name};
}

sub replay_bits {
    my $recorded = do { local $INPUT_RECORD_SEPARATOR = undef; <DATA> };
    my %want;
    for my $line ( split /\n/xms, $recorded ) {
        my ( $single, $z, $name, $bits ) = split /\s+/xms, $line;
        $want{"$single $z $name"} = $bits;
    }
    my @names = qw(covariance covariance_unscaled standard_errors correlation lm_work_len
        lm_robust_work_len nelder_mead_work_len powell_work_len levenberg_marquardt
        levenberg_marquardt_weighted levenberg_marquardt_fd levenberg_marquardt_robust
        nelder_mead nelder_mead_bounded powell powell_bounded);
    my @cases;
    for my $name (@names) {
        for my $single ( 0, 1 ) {
            push @cases, "$single 1 $name", "$single 2 $name";
        }
    }
    is scalar keys %want, 64, 'all Rust reference cases present';
    for my $case (@cases) {
        my ( $single, $z, $name ) = split /\s+/xms, $case;
        my $expected = $want{$case};
        my $args     = arguments( $name, $z, $single );
        my $public   = $name . ( $single ? '_f32' : q{} );
        my $result   = Math::RiceMath::OptimSmall->can($public)->( @{$args} );
        my @values;
        if ( $name =~ /\A(?:covariance|standard_errors|correlation)/xms ) {
            my $index = $name eq 'covariance' ? 4 : $name eq 'covariance_unscaled' ? 3 : 2;
            @values = @{ $args->[$index] };
        }
        elsif ( ref $result eq 'HASH' ) {
            @values
                = ( @{ $result->{x} },
                @{$result}{qw(value iterations evaluations jacobians stop)} );
        }
        else { @values = ($result); }
        my @hex
            = map { unpack $single ? 'H8' : 'H16', scalar reverse pack $single ? 'f<' : 'd<', $_ }
            @values;
        is join( q{,}, @hex ), $expected, "$public input $z core bits";
    }
    return;
}

# Given invalid inputs, when called, then each module throws its class with the C detail fields.
sub check_errors {
    my %bad = (
        covariance          => [ [ 1, 1 ],          1, 2, 1, [ (0) x 4 ],             [ (0) x 6 ] ],
        levenberg_marquardt => [ sub { return; },   sub { return; }, [],    2, undef, [0] ],
        nelder_mead         => [ sub { return 0; }, [],              undef, [0] ],
        powell              => [ sub { return 0; }, [],              undef, [0] ],
    );
    for my $name ( sort keys %bad ) {
        for my $single ( 0, 1 ) {
            my $public = $name . ( $single ? '_f32' : q{} );
            my $error  = dies { Math::RiceMath::OptimSmall->can($public)->( @{ $bad{$name} } ); };
            isa_ok $error, ['Math::RiceMath::OptimSmall::Error::InvalidInput'];
            my $position = $name eq 'levenberg_marquardt' ? 3   : 2;
            my $field    = $name eq 'covariance'          ? 'm' : 'x';
            my $reason   = $field eq 'm' ? 'must exceed n'      : 'must be nonempty and finite';
            is [map { $error->$_ }
                    qw(status kind kind_name field reason position
                    expected found index expected_value found_value)
                ],
                [
                ( $position + 1 ) * 256 + 1, 1, 'invalid_input', $field,
                $reason, $position, (undef) x 5
                ],
                "$public C details";
        }
    }
    return;
}

# Given any callback that dies, when C returns, then the same exception survives.
sub check_callbacks {
    my @minimizers = grep { /\A(?:levenberg|nelder|powell)/xms && !/(?:work_len|_f32)/xms }
        @Math::RiceMath::OptimSmall::EXPORT_OK;
    for my $name (@minimizers) {
        for my $single ( 0, 1 ) {
            my $public = $name . ( $single ? '_f32' : q{} );
            for my $slot ( 0 .. ( $name =~ /\Alevenberg/xms && $name !~ /_fd\z/xms ? 1 : 0 ) ) {
                for my $exception ( bless( {}, 'Local::CallbackError' ), "callback stopped\n" ) {
                    my $args = arguments( $name, 1, $single );
                    $args->[$slot] = sub {
                        die $exception;    ## no critic (ErrorHandling::RequireCarping) -- Test exact callback exception propagation.
                    };
                    is dies { Math::RiceMath::OptimSmall->can($public)->( @{$args} ); },
                        $exception, "$public callback $slot exception unchanged";
                }
            }
            my $args = arguments( $name, 1, $single );
            ok lives { Math::RiceMath::OptimSmall->can($public)->( @{$args} ); },
                "$public next call has fresh exception state";
        }
    }
    return;
}

# Given exported names, when POD is checked, then every name is documented.
sub check_pod {
    open my $pod, q{<}, "$Bin/../lib/Math/RiceMath/OptimSmall.pm" or croak $OS_ERROR;
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$pod> };
    close $pod or croak $OS_ERROR;
    $text =~ s/.*__END__//xms;
    for my $name (@Math::RiceMath::OptimSmall::EXPORT_OK) {
        like $text, qr/\b\Q$name\E\b/xms, "$name has POD";
    }
    return;
}
replay_bits();
check_errors();
check_callbacks();
check_pod();
done_testing;
__DATA__
0 1 covariance 3ff5555555555554,bfe5555555555556,bfe5555555555555,3ff5555555555557
0 1 covariance_unscaled 3fe5555555555554,bfd5555555555556,bfd5555555555555,3fe5555555555557
0 1 standard_errors 4000000000000000,4008000000000000
0 1 correlation 3ff0000000000000,3fc5555555555555,3fc5555555555555,3ff0000000000000
0 1 lm_work_len 402c000000000000
0 1 lm_robust_work_len 4035000000000000
0 1 nelder_mead_work_len 401c000000000000
0 1 powell_work_len 4010000000000000
0 1 levenberg_marquardt 3feffffffffaeac1,3bb025e3df70a000,4010000000000000,4010000000000000,4010000000000000,4000000000000000
0 1 levenberg_marquardt_weighted 3feffffffffaeac1,3bbd110092312001,4010000000000000,4010000000000000,4010000000000000,4000000000000000
0 1 levenberg_marquardt_fd 3feffffffffaeac1,3bb025e3df70a000,4010000000000000,4020000000000000,4010000000000000,4000000000000000
0 1 levenberg_marquardt_robust 3feffffffffaeac1,3bb025e3df70a000,4000000000000000,4020000000000000,4014000000000000,0000000000000000
0 1 nelder_mead 3ff00000013a05e8,bff00000012fc762,3c874d6094431e20,404e800000000000,405ec00000000000,0000000000000000,0000000000000000
0 1 nelder_mead_bounded 3ff00000013a05e8,bff00000012fc762,3c874d6094431e20,404e800000000000,405ec00000000000,0000000000000000,0000000000000000
0 1 powell 3fefffffffffffff,bff0000000000000,3950000000000000,4000000000000000,4041800000000000,0000000000000000,0000000000000000
0 1 powell_bounded 3ff0000000000000,bfefffffffffffff,3950000000000000,4000000000000000,403a000000000000,0000000000000000,0000000000000000
0 2 covariance 4005555555555554,bff5555555555556,bff5555555555555,4005555555555557
0 2 covariance_unscaled 3fc5555555555554,bfb5555555555556,bfb5555555555555,3fc5555555555557
0 2 standard_errors 4006a09e667f3bcd,4010f876ccdf6cd9
0 2 correlation 3ff0000000000000,3fc5555555555555,3fc5555555555555,3ff0000000000000
0 2 lm_work_len 403a000000000000
0 2 lm_robust_work_len 4041000000000000
0 2 nelder_mead_work_len 402e000000000000
0 2 powell_work_len 4024000000000000
0 2 levenberg_marquardt 3ffffffffffaeac1,3bd025e3df70a000,4010000000000000,4010000000000000,4010000000000000,4000000000000000
0 2 levenberg_marquardt_weighted 3ffffffffffaeac1,3bdd110092312001,4010000000000000,4010000000000000,4010000000000000,4000000000000000
0 2 levenberg_marquardt_fd 3ffffffffffaeac1,3bd025e3df70a000,4010000000000000,4020000000000000,4010000000000000,4000000000000000
0 2 levenberg_marquardt_robust 3ffffffffffaeac1,3bd025e3df70a000,4000000000000000,4020000000000000,4014000000000000,0000000000000000
0 2 nelder_mead 3ffffffffe1d861a,bffffffffec18890,3c9465f0c8722e90,4050800000000000,4060400000000000,0000000000000000,0000000000000000
0 2 nelder_mead_bounded 3ffffffffe1d861a,bffffffffec18890,3c9465f0c8722e90,4050800000000000,4060400000000000,0000000000000000,0000000000000000
0 2 powell 4000000000000000,c000000000000000,0000000000000000,4000000000000000,4042800000000000,0000000000000000,0000000000000000
0 2 powell_bounded 4000000000000000,bfffffffffffffff,3970000000000000,4000000000000000,403a000000000000,0000000000000000,0000000000000000
1 1 covariance 3faaaaaa,bf2aaaaa,bf2aaaa9,3faaaaaa
1 1 covariance_unscaled 3f2aaaaa,beaaaaaa,beaaaaa9,3f2aaaaa
1 1 standard_errors 40000000,40400000
1 1 correlation 3f800000,3e2aaaab,3e2aaaab,3f800000
1 1 lm_work_len 41600000
1 1 lm_robust_work_len 41a80000
1 1 nelder_mead_work_len 40e00000
1 1 powell_work_len 40800000
1 1 levenberg_marquardt 3f7ffffa,2ab40000,40400000,40400000,40400000,40000000
1 1 levenberg_marquardt_weighted 3f7ffffa,2b21ffff,40400000,40400000,40400000,40000000
1 1 levenberg_marquardt_fd 3f7ffffa,2ab40000,40400000,40c00000,40400000,40000000
1 1 levenberg_marquardt_robust 3f7ffffa,2ab40000,40000000,40e00000,40800000,00000000
1 1 nelder_mead 3f7ff550,bf7ffd30,32f44400,41f00000,42780000,00000000,00000000
1 1 nelder_mead_bounded 3f7ff550,bf7ffd30,32f44400,41f00000,42780000,00000000,00000000
1 1 powell 3f800000,bf800000,00000000,40000000,420c0000,00000000,00000000
1 1 powell_bounded 3f800000,bf800000,00000000,40000000,41d00000,00000000,00000000
1 2 covariance 402aaaaa,bfaaaaaa,bfaaaaa9,402aaaaa
1 2 covariance_unscaled 3e2aaaaa,bdaaaaaa,bdaaaaa9,3e2aaaaa
1 2 standard_errors 403504f3,4087c3b6
1 2 correlation 3f800000,3e2aaaab,3e2aaaab,3f800000
1 2 lm_work_len 41d00000
1 2 lm_robust_work_len 42080000
1 2 nelder_mead_work_len 41700000
1 2 powell_work_len 41200000
1 2 levenberg_marquardt 3ffffffa,2bb40000,40400000,40400000,40400000,40000000
1 2 levenberg_marquardt_weighted 3ffffffa,2c21ffff,40400000,40400000,40400000,40000000
1 2 levenberg_marquardt_fd 3ffffffb,2b7a0000,40400000,40c00000,40400000,40000000
1 2 levenberg_marquardt_robust 3ffffffa,2bb40000,40000000,40e00000,40800000,00000000
1 2 nelder_mead 4000011c,c0000340,333cb100,42080000,42880000,00000000,00000000
1 2 nelder_mead_bounded 4000011c,c0000340,333cb100,42080000,42880000,00000000,00000000
1 2 powell 40000000,c0000000,00000000,40000000,42140000,00000000,00000000
1 2 powell_bounded 40000000,c0000000,00000000,40000000,41d00000,00000000,00000000
