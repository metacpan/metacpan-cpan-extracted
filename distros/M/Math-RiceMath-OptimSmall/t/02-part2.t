#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::OptimSmall qw(golden);
use English                    qw(-no_match_vars);
use FindBin                    qw($Bin);
use Carp                       qw(croak);

# Given a bare CPAN tester, when no C library is installed, then native tests skip.
sub skip_without_library {
    return if -e "$Bin/../../.git";
    return if defined $ENV{RICEMATH_OPTIMSMALL_LIB} || defined $ENV{RICEMATH_OPTIM_SMALL_LIB};
    return if eval { Math::RiceMath::OptimSmall::FFI::find_library(); };
    plan( skip_all => 'native C library is not installed' );
    return;
}
skip_without_library();

# Given a missing override, when first called, then both search locations are named.
{
    local $ENV{RICEMATH_OPTIMSMALL_LIB} = '/nonexistent/optim-small-library';
    my $error = dies {
        golden( sub { return 0; }, -1, 1 );
    };
    isa_ok $error, ['Math::RiceMath::OptimSmall::Error::LibraryNotFound'];
    like "$error", qr/RICEMATH_OPTIMSMALL_LIB.*target\/release/xms, 'lookup diagnostics';
}

# Given two inputs per precision, when called, then the recorded Rust core bits agree.
# These bits were recorded from one Rust core run, as documented in python/tests/test_part1.py.
my $recorded = do { local $INPUT_RECORD_SEPARATOR = undef; <DATA> };
for my $line ( split /;/xms, $recorded ) {
    $line =~ s/\A\s+|\s+\z//gxms;
    my ( $single, $z, $name, $expected ) = split /\s+/xms, $line;
    my ( $x, $out, $lower, $v ) = ( [$z], [0], [ 2 * $z ], [$z] );
    my $identity = sub { return $_[0][0]; };
    my %args     = (
        golden                => [ sub { return $_[0] * $_[0]; },        -$z, 3 * $z ],
        brent_min             => [ sub { return $_[0] * $_[0]; },        -$z, 3 * $z ],
        bracket_min           => [ sub { return $_[0] * $_[0]; },        $z,  2 * $z ],
        gradient_richardson   => [ $identity,                            $x,  $out ],
        derivative_richardson => [ sub { return $_[0]; },                $z ],
        gradient_fd           => [ $identity,                            $x, $out ],
        hessian_fd            => [ $identity,                            $x, $out ],
        jacobian_fd           => [ sub { $_[1][0] = $_[0][0]; return; }, $x, [$z], $out, [0] ],
        cholesky_factor       => [ [ 4 * $z * $z ],                      1 ],
        cholesky_solve        => [ $lower,                               1, [$z] ],
        cholesky_logdet       => [ $lower,                               1 ],
        cholesky_inverse      => [ $lower,                               1, $out ],
        cholesky_rank1_update => [ $lower,                               1, $v ],
    );
    my $public = $name . ( $single ? '_f32' : q{} );
    my $result = Math::RiceMath::OptimSmall->can($public)->( @{ $args{$name} } );
    my @values
        = ref $result eq 'HASH'
        ? @{$result}{
          $name eq 'bracket_min'           ? qw(a b c fa fb fc evaluations)
        : $name eq 'derivative_richardson' ? qw(value evaluations)
        :                                    qw(x value lo hi iterations evaluations stop)
        }
        : $name =~ /\A(?:gradient|hessian|jacobian)/xms ? ( @{$out}, $result )
        : $name eq 'cholesky_factor'                    ? @{ $args{$name}[0] }
        : $name eq 'cholesky_rank1_update'              ? ( @{$lower}, @{$v} )
        : $name eq 'cholesky_solve'                     ? @{ $args{$name}[2] }
        : $name eq 'cholesky_inverse'                   ? @{$out}
        :                                                 ($result);
    my @hex = map { unpack $single ? 'H8' : 'H16', scalar reverse pack $single ? 'f<' : 'd<', $_ }
        @values;
    is join( q{,}, @hex ), $expected, "$public input $z core bits";
    is $x,                 [$z],      "$public restores x";
}

# Given invalid module inputs, when called, then typed C details survive.
for my $name (qw(golden bracket_min brent_min)) {
    my $error = dies {
        Math::RiceMath::OptimSmall->can($name)->( sub { return 0; }, 1, 1 );
    };
    isa_ok $error, ['Math::RiceMath::OptimSmall::Error::InvalidInput'];
    is [ map { $error->$_ } qw(status kind kind_name field reason position) ],
        [ 1025, 1, 'invalid_input', 'b', 'must differ from a', 3 ], "$name C details";
}
my $bad = dies {
    Math::RiceMath::OptimSmall::gradient_fd( sub { return 0; }, [], [] );
};
isa_ok $bad, ['Math::RiceMath::OptimSmall::Error::InvalidInput'];
is $bad->field, 'x', 'core field';
my $pivot = dies { Math::RiceMath::OptimSmall::cholesky_factor( [0], 1 ); };
isa_ok $pivot, ['Math::RiceMath::OptimSmall::Error::NotPositiveDefinite'];
is $pivot->index, 0, 'present zero pivot';
ok !defined $pivot->found, 'absent numeric field';

# Given callback failures, when C returns, then every callback shape preserves identity.
my $sentinel = bless {}, 'Local::CallbackError';
for my $name (qw(golden gradient_fd jacobian_fd)) {
    my @args
        = $name eq 'golden'      ? ( -1, 1 )
        : $name eq 'gradient_fd' ? ( [1], [0] )
        :                          ( [1], [1], [0], [0] );
    is dies {
        Math::RiceMath::OptimSmall->can($name)->( sub { croak $sentinel; }, @args );
    }, $sentinel, "$name callback exception identity";
}

# Given exported names, when POD is checked, then every name is documented.
open my $pod, q{<}, "$Bin/../lib/Math/RiceMath/OptimSmall.pm" or croak $OS_ERROR;
my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$pod> };
close $pod or croak $OS_ERROR;
$text =~ s/.*__END__//xms;
for my $name (@Math::RiceMath::OptimSmall::EXPORT_OK) {
    like $text, qr/\b\Q$name\E\b/xms, "$name has POD";
}
done_testing;
__DATA__
0 1 golden be1cad66a7a4a890,3c49b31f449e1b83,be4ac8fe37667eb2,3e50fa2beb5ffd44,4043800000000000,4044800000000000,0000000000000000;0 1 brent_min bc9c000000000000,3948800000000000,be50000001c00000,3e4ffffffc800000,4014000000000000,4018000000000000,0000000000000000;0 1 bracket_min 3ff0000000000000,bfe3c6ef372fe950,c009e3779b97f4a8,3ff0000000000000,3fd8722191a02d62,4024f1bbcdcbfa54,4010000000000000;0 1 gradient_richardson 3ff0000000000000,4010000000000000;0 1 derivative_richardson 3ff0000000000000,4010000000000000;0 1 gradient_fd 3ff0000000000000,4000000000000000;0 1 jacobian_fd 3ff0000000000000,3ff0000000000000;0 1 hessian_fd 0000000000000000,4008000000000000;0 1 cholesky_factor 4000000000000000;0 1 cholesky_solve 3fd0000000000000;0 1 cholesky_logdet 3ff62e42fefa39ef;0 1 cholesky_inverse 3fd0000000000000;0 1 cholesky_rank1_update 4001e3779b97f4a8,3ff0000000000000;
0 2 golden 3e1e4685b32811b0,3c4ca4d61b098d9f,be48e495dc33fd99,3e45820ce8a5fbbe,4044800000000000,4045800000000000,0000000000000000;0 2 brent_min bcac000000000000,3968800000000000,be50000003800001,3e4ffffff9000002,4014000000000000,4018000000000000,0000000000000000;0 2 bracket_min 4000000000000000,bff3c6ef372fe950,c019e3779b97f4a8,4010000000000000,3ff8722191a02d62,4044f1bbcdcbfa54,4010000000000000;0 2 gradient_richardson 3ff0000000000000,4010000000000000;0 2 derivative_richardson 3ff0000000000000,4010000000000000;0 2 gradient_fd 3ff0000000000000,4000000000000000;0 2 jacobian_fd 3ff0000000000000,3ff0000000000000;0 2 hessian_fd 0000000000000000,4008000000000000;0 2 cholesky_factor 4010000000000000;0 2 cholesky_solve 3fc0000000000000;0 2 cholesky_logdet 40062e42fefa39ef;0 2 cholesky_inverse 3fb0000000000000;0 2 cholesky_rank1_update 4011e3779b97f4a8,4000000000000000;
1 1 golden b720ecb0,2eca516e,b9356ba0,39859b3b,41980000,41a80000,00000000;1 1 brent_min b2800000,25800000,b9b506f3,39b502f3,40a00000,40c00000,00000000;1 1 bracket_min 3f800000,bf1e377a,c04f1bbe,3f800000,3ec3910d,41278de0,40800000;1 1 gradient_richardson 3f800000,40800000;1 1 derivative_richardson 3f800000,40800000;1 1 gradient_fd 3f800000,40000000;1 1 jacobian_fd 3f800000,3f800000;1 1 hessian_fd 00000000,40400000;1 1 cholesky_factor 40000000;1 1 cholesky_solve 3e800000;1 1 cholesky_logdet 3fb17218;1 1 cholesky_inverse 3e800000;1 1 cholesky_rank1_update 400f1bbd,3f800000;
1 2 golden b7a0ecb0,2fca516e,b9b56ba0,393fb210,41a00000,41b00000,00000000;1 2 brent_min b3000000,26800000,b9b508f3,39b500f3,40a00000,40c00000,00000000;1 2 bracket_min 40000000,bf9e377a,c0cf1bbe,40800000,3fc3910d,42278de0,40800000;1 2 gradient_richardson 3f800000,40800000;1 2 derivative_richardson 3f800000,40800000;1 2 gradient_fd 3f800000,40000000;1 2 jacobian_fd 3f800000,3f800000;1 2 hessian_fd 00000000,40400000;1 2 cholesky_factor 40800000;1 2 cholesky_solve 3e000000;1 2 cholesky_logdet 40317218;1 2 cholesky_inverse 3d800000;1 2 cholesky_rank1_update 408f1bbd,40000000
