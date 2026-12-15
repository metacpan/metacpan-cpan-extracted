package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin;
use Carp                      qw(croak);
use POSIX                     ();
use Math::RiceMath::Uncertain qw(Uncertain McResult monte_carlo correlated_values);

sub source {
    my ($path) = @_;
    open my $fh, q{<}, File::Spec->catfile( $FindBin::Bin, 'fixtures', $path ) or croak $!;
    local $/ = undef;
    my $text = <$fh>;
    close $fh;
    return $text;
}
my $spec = source("monte-carlo.md");

sub setting {
    my ($key) = @_;
    $spec =~ /\Q$key\E\s*`?([\d.]+)/x or croak "missing setting $key";
    return 0 + $1;
}
my $tol   = setting("agreement tolerance");
my $count = 0;

# Given Rust stream pins, when replayed, then integer digits match exactly.
# Floating summaries use the Rust statistical tolerance: Perl uses host libm.
# Keep the source snapshot as text so source linters do not scan it as Rust code.
my $rust   = source("mc.rs.txt");
my @blocks = $rust =~ /let\s+seed\s*=\s*([\d_]+)(?:u64|_u64);(.*?)(?=\n[ ]{8}\})/xsg;
while (@blocks) {
    my ( $seed, $block ) = splice @blocks, 0, 2;
    $seed =~ s/_//xg;
    my @arrays = $block =~ /let\s+expected\s*=\s*\[(.*?)\];/xsg;
    ## no critic (Subroutines::ProtectPrivateSubs) -- Replay the Rust unit tests of the internal generator.
    my $rng  = Math::RiceMath::Uncertain::Mc::_rng_new($seed);
    my @bits = $arrays[0] =~ /([\d_]+)/xg;
    for my $bits (@bits) {
        $bits =~ s/_//xg;
        ## no critic (Subroutines::ProtectPrivateSubs) -- Pin unsigned stream digits before floating conversion.
        is( "" . Math::RiceMath::Uncertain::Mc::_next($rng), $bits, "u64 stream seed $seed" );
    }
    for my $kind ( 1, 2 ) {
        my @expected = map {s/_//xgr} $arrays[$kind] =~ /([\d_]+)/xg;
        my @draws;
        if ( $kind == 1 ) {
            ## no critic (Subroutines::ProtectPrivateSubs) -- Rust pins the uniform conversion separately.
            my $uniform = Math::RiceMath::Uncertain::Mc::_rng_new($seed);
            ## no critic (Subroutines::ProtectPrivateSubs) -- Check uniforms before host transcendental math.
            @draws = map { Math::RiceMath::Uncertain::Mc::_uniform($uniform) } @expected;
        }
        else {
            monte_carlo(
                [ Uncertain->new( 0, 1 ) ],
                sub { push @draws, $_[0][0]; return $_[0][0] },
                scalar @expected, $seed
            );
        }
        for my $bits (@expected) {
            my $actual = shift @draws;
            my $want   = unpack q{d}, pack q{Q}, $bits;
            if ( $kind == 1 ) { is( $actual, $want, "exact uniform seed $seed" ) }
            else { ok( abs( $actual - $want ) <= $tol * abs($want), "normal seed $seed" ) }
        }
    }
    my ($summary) = $block =~ /\[r.mean,\s*r.std_dev,\s*r.low,\s*r.high\].*?\[([^\]]+)\]/xs;
    my @expected  = map {s/_//xgr} $summary =~ /([\d_]+)/xg;
    my $r         = monte_carlo( [ Uncertain->new( 3, 2 ) ], sub { 2 * $_[0][0] - 1 }, 16, $seed );
    for my $field (qw(mean std_dev low high)) {
        my $want = unpack q{d}, pack q{Q}, shift @expected;
        ok( abs( $r->{$field} - $want ) <= $tol * abs($want), "Rust summary $field seed $seed" );
    }
    $count++;
}
is( $count, 2, "both Rust seed endpoints replayed" );

# Given exact callback values, when sampled, then the summary and call count are exact.
my @ys = ( -1, 1, 3 );
my $r  = monte_carlo( [], sub { shift @ys }, 3, 0 );
is( $r,
    McResult->new( samples => 3, mean => 1, std_dev => 2, low => -1, high => 3 ),
    "exact summary"
);
is( scalar @ys, 0, "callback called three times" );
$count++;
for my $row (
    [ 1,    0,  0 ],
    [ 2,    0,  1 ],
    [ 39,   0,  38 ],
    [ 40,   0,  38 ],
    [ 41,   1,  39 ],
    [ 79,   1,  77 ],
    [ 80,   1,  77 ],
    [ 81,   2,  78 ],
    [ 1000, 24, 974 ]
    )
{
    my ( $n, $lo, $hi ) = @{$row};
    my $i = $n;
    my $v = monte_carlo( [], sub { --$i }, $n, 0 );
    is( [ $v->{low}, $v->{high}, $i ], [ $lo, $hi, 0 ], "sorted nearest ranks $n" );
    $count++;
}

# Given invalid inputs, when sampled, then NaN fields return without evaluating f.
my $calls = 0;
my $f     = sub { $calls++; return 7 };
for my $row ( [ [], 0 ], [ [ Uncertain->new( 0, POSIX::HUGE_VAL() ) ], 3 ] ) {
    my $v = monte_carlo( $row->[0], $f, $row->[1], 0 );
    is( $v->{samples}, $row->[1], "invalid summary retains sample count" );
    ok( POSIX::isnan( $v->{$_} ), "invalid $_ is NaN" ) for qw(mean std_dev low high);
    $count++;
}
is( $calls, 0, "invalid draws skip callback" );
$r = monte_carlo( [], $f, 1, 0 );
is( [ $r->{mean}, $r->{low}, $r->{high}, $calls ], [ 7, 7, 7, 1 ], "single draw" );
ok( POSIX::isnan( $r->{std_dev} ), "single draw deviation NaN" );
$count++;
for my $row ( [ [], sub {4}, 100, 4 ],
    [ [ Uncertain->new( 3, 0 ) ], sub { 2 * $_[0][0] - 1 }, 3, 5 ] )
{
    my $v = monte_carlo( $row->[0], $row->[1], $row->[2], 1 );
    is( [ $v->{mean}, $v->{std_dev}, $v->{low}, $v->{high} ],
        [ $row->[3], 0, $row->[3], $row->[3] ], "constant" );
    $count++;
}
my $x = Uncertain->new( 3, 2 );
$r = monte_carlo( [ $x, $x ], sub { $_[0][1] - $_[0][0] }, 17, 7 );
is( [ $r->{mean}, $r->{std_dev}, $r->{low}, $r->{high} ], [ 0, 0, 0, 0 ], "shared input cancels" );
$count++;
my $mc = McResult->new( samples => 3, mean => 0, std_dev => 2, low => -2, high => 2 );
for my $sd ( 1, 3 ) {
    ok( $mc->agrees_with( Uncertain->new( 0,  $sd ), 0.5 ), "agreement boundary" );
    ok( !$mc->agrees_with( Uncertain->new( 0, $sd ), POSIX::nextafter( 0.5, 0 ) ),
        "below boundary" );
    $count++;
}
for my $t ( 0, -0.5, POSIX::nan() ) {
    is( !!$mc->agrees_with( Uncertain->new( 0, 2 ), $t ), $t == 0 ? !!1 : !!0, "tolerance edge" );
    $count++;
}
my $zero = McResult->new( std_dev => 0 );
ok( $zero->agrees_with( Uncertain->new( 0,  0 ), 0 ),   "zero spread agreement" );
ok( !$zero->agrees_with( Uncertain->new( 0, 2 ), 0.5 ), "zero spread disagreement" );
ok( !McResult->new( std_dev => POSIX::nan() )->agrees_with( Uncertain->new( 0, 2 ), 0.5 ),
    "NaN disagreement" );

# Given normal inputs, when linear and exponential functions run, then Rust bounds hold.
my $bc = correlated_values( [ 1, -0.5 ], [ [ 0.04, 0.012 ], [ 0.012, 0.09 ] ] );
$r = monte_carlo(
    [ Uncertain->new( 2, 0.3 ), @{$bc} ],
    sub { 3 * $_[0][0] - 2 * $_[0][1] + 0.5 * $_[0][2] + 1 },
    setting("linear sample count"),
    setting("seed value")
);
my $sd = sqrt( 9 * 0.09 + 4 * 0.04 + 0.25 * 0.09 - 2 * 0.012 );
ok( $r->agrees_with( Uncertain->new( 4.75, $sd ), $tol ), "linear spread" );
ok( abs( $r->{mean} - 4.75 ) <= $tol * $sd,               "linear mean" );
ok( $r->{low} < 4.75 && $r->{high} > 4.75,                "linear quantiles" );
$count++;
$r = monte_carlo(
    [ Uncertain->new( 1, 0.5 ) ], sub { exp( $_[0][0] ) },
    setting("exp sample count"),  setting("seed value")
);
my $mean = exp(1.125);
ok( abs( $r->{mean} / $mean - 1 ) <= $tol,                                     "lognormal mean" );
ok( abs( $r->{std_dev} / ( $mean * sqrt( POSIX::expm1(0.25) ) ) - 1 ) <= $tol, "lognormal spread" );
ok( !$r->agrees_with( Uncertain->new( 0, exp(1) * 0.5 ), $tol ), "linear underestimate" );
$count++;
my $inputs = [ Uncertain->new( 1, 0.2 ), Uncertain->new( -3, 1.5 ) ];
my $fun    = sub { sin( $_[0][0] ) * $_[0][1] };
is( monte_carlo( $inputs, $fun, 10_000, 7 ),
    monte_carlo( $inputs, $fun, 10_000, 7 ),
    "seed reproducibility"
);
isnt(
    monte_carlo( $inputs, $fun, 10_000, 7 ),
    monte_carlo( $inputs, $fun, 10_000, 8 ),
    "different seeds"
);
$count++;
my $error  = q{Math::RiceMath::Uncertain::Error::NonFiniteCovariance}->new();
my $thrown = dies {
    monte_carlo( [], sub { croak $error }, 2, 0 )
};
is( $thrown, $error, "callback error propagates unchanged" );
$r = monte_carlo( [], sub { POSIX::nan() }, 2, 0 );
ok( POSIX::isnan( $r->{$_} ), "NaN output $_" ) for qw(mean std_dev low high);
diag("Replayed $count rows, plus uniform and normal stream pins and callback edges");
done_testing;
1;
