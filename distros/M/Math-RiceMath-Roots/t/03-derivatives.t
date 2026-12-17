package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
my $dist   = dirname( dirname( abs_path(__FILE__) ) );
my $repo   = dirname($dist);
my $loaded = eval { require Math::RiceMath::Roots; 1; };

if ( !$loaded ) {
    my $error = $@;
    croak $error if $ENV{RICEMATH_ROOTS_LIB} || "$error" !~ /LibraryNotFound/x;
    plan( skip_all => 'native library is not installed' );
}
## no critic (ErrorHandling::RequireCheckingReturnValueOfEval, ErrorHandling::RequireCarping) -- Exception tests inspect the saved error directly.

# Bits written from one run of the scalar Rust solver through the C library.
my %want = (
    newton => [ qw(3ff6a09e667f3bcc bcc0000000000000 3ff6a09e667f3bcc 3ff6a09e667f3bcd), 36, 38 ],
    halley => [ qw(3ff6a09e667f3bcc bcc0000000000000 3ff6a09e667f3bcc 3ff6a09e667f3bcd), 8,  10 ],
    newton_f32 => [ qw(3fb504f3 b39302ae 3fb504f3 3fb504f7), 15, 17 ],
    halley_f32 => [ qw(3fb504f3 b39302ae 3fb504f3 3fb504f8), 18, 20 ],
);
my $nan = 9**9**9 / 9**9**9;
for my $name ( sort keys %want ) {
    my $solve = Math::RiceMath::Roots->can($name);
    my $pack  = $name =~ /_f32/x ? 'f>' : 'd>';
    my $r     = $solve->( sub { my ($x) = @_; return ( $x * $x - 2, 2 * $x, 2 ); }, 0, 2, 1 );
    my @w     = @{ $want{$name} };
    is( [ map { unpack 'H*', pack $pack, $r->{$_} } qw(root value lo hi) ],
        [ @w[ 0 .. 3 ] ],
        "$name bits"
    );
    is( [ @{$r}{qw(iterations evaluations stop)} ], [ @w[ 4, 5 ], 'tolerance' ], "$name counts" );
    my $b = $solve->( sub { my ($x) = @_; return ( $x * $x - 2, $nan, $nan ); }, 0, 2, 1 );
    ok( abs( $b->{root} - sqrt 2 ) < 1e-5 && $b->{iterations} > 15,
        "$name bisects on NaN derivative" );
    eval {
        $solve->( sub { return 1; }, 0, 2, 1 );
    };
    like( $@, qr/returned\s1\svalues;\sexpected\s[23]/x, "$name short callback message" );
    my $exception = bless {}, 'Local::Exception';
    eval {
        $solve->( sub { die $exception; }, 0, 2, 1 );
    };
    is( $@, $exception, "$name die preserved" );
}
my $pod = do { local ( @ARGV, $/ ) = ("$dist/lib/Math/RiceMath/Roots.pm"); <> };
for my $name (@Math::RiceMath::Roots::EXPORT_OK) {
    ( my $base = $name ) =~ s/_f32\z//x;
    like( $pod, qr/^=head2 [^\n]*\b\Q$base\E\b/mx, "POD for $name" );
}
done_testing();
1;
