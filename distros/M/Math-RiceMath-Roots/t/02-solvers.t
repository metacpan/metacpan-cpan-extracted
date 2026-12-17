package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use POSIX qw(nan);
my $loaded = eval { require Math::RiceMath::Roots; 1; };
if ( !$loaded ) {
    my $error = $@;
    croak $error if $ENV{RICEMATH_ROOTS_LIB} || "$error" !~ /LibraryNotFound/x;
    plan( skip_all => 'native library is not installed' );
}
## no critic (ErrorHandling::RequireCheckingReturnValueOfEval, ErrorHandling::RequireCarping, References::ProhibitDoubleSigils) -- Exception tests inspect the saved error directly.

# Bits and counts below were written from one run of the scalar Rust solver
# through the C library on x*x*x - 2*x - 5 over [2, 3].
my %want = (
    brent   => [ qw(4000c1a435081d9e 3d94d20000000000 4000c1a4350814d0 4000c1a435081d9e), 17, 19 ],
    toms748 => [ qw(4000c1a4350819e4 3cf0000000000000 4000c1a435081116 4000c1a4350819e4), 4,  10 ],
    chandrupatla =>
        [ qw(4000c1a435081c90 3d8ddc0000000000 4000c1a4350813c2 4000c1a435081c90), 6, 8 ],
    itp     => [ qw(4000c1a4350819e3 bcd0000000000000 4000c1a4350819e3 4000c1a4350819e4), 9,  11 ],
    ridders => [ qw(4000c1a4350819e3 bcd0000000000000 4000c1a4350819e3 4000c1a4350826cc), 39, 47 ],
    brent_f32        => [ qw(40060d22 3574d861 40060d20 40060d22), 12, 14 ],
    toms748_f32      => [ qw(40060d21 b5eabe4e 40060d21 40060d23), 3,  8 ],
    chandrupatla_f32 => [ qw(40060d22 3574d861 40060d20 40060d22), 5,  7 ],
    itp_f32          => [ qw(40060d22 3574d861 40060d1e 40060d22), 6,  8 ],
    ridders_f32      => [ qw(40060d22 3574d861 40060d21 40060d22), 6,  12 ],
);
my $cubic = sub { my ($x) = @_; return $x * $x * $x - 2 * $x - 5; };
for my $name ( sort keys %want ) {
    my $solve  = Math::RiceMath::Roots->can($name);
    my $pack   = $name =~ /_f32/x ? 'f>' : 'd>';
    my $result = $solve->( $cubic, 2, 3 );
    my @w      = @{ $want{$name} };
    is( [ map { unpack 'H*', pack $pack, $result->{$_} } qw(root value lo hi) ],
        [ @w[ 0 .. 3 ] ],
        "$name bits"
    );
    is( [ @{$result}{qw(iterations evaluations stop)} ],
        [ @w[ 4, 5 ], 'tolerance' ],
        "$name counts"
    );
    eval {
        $solve->( sub { $_[0] * $_[0] + 1 }, -1, 1 );
    };
    isa_ok( $@, ['Math::RiceMath::Roots::Error::NoSignChange'], "$name no sign change" );
    is( [ map { $@->$_() } qw(lo hi f_lo f_hi) ], [ -1, 1, 2, 2 ], "$name detail" );
    eval { $solve->( $cubic, nan(0), 3 ); };
    isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], "$name NaN end" );
    like( $@->reason, qr/\S/x, "$name reason text" );
    eval { $solve->( $cubic, 2, 3, max_iter => 1 ); };
    isa_ok( $@, ['Math::RiceMath::Roots::Error::IterationLimit'], "$name iteration limit" );
    ok( defined $@->best && defined $@->lo && defined $@->hi, "$name limit fields" );
    is( $@->iterations, 1, "$name limit iterations" );
    ok( $@->evaluations >= 2, "$name limit evaluations" );
    my $message = "boom\n";
    eval {
        $solve->( sub { die $message; }, 2, 3 );
    };
    is( $@, $message, "$name die preserved" );
}
for my $suffix ( q{}, '_f32' ) {
    my $expand = Math::RiceMath::Roots->can("expand_bracket$suffix");
    my $r      = $expand->( sub { $_[0] - 10 }, 0, 1, factor => 2, max_steps => 60 );
    is( [ @{$r}{qw(lo hi f_lo f_hi evaluations)} ],
        [ -15.5, 16.5, -25.5, 6.5, 12 ],
        "expand $suffix"
    );
    eval {
        $expand->( sub { $_[0] * $_[0] + 1 }, 0, 1, max_steps => 3 );
    };
    isa_ok( $@, ['Math::RiceMath::Roots::Error::NoSignChange'], "expand no sign change $suffix" );
    eval {
        $expand->( sub { $_[0] - 10 }, 0, 1, factor => 1 );
    };
    isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], "expand bad factor $suffix" );
}
done_testing();
1;
