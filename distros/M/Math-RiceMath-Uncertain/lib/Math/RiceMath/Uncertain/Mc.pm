package Math::RiceMath::Uncertain::Mc;
use strict;
use warnings;
use Exporter q{import};
use POSIX                                ();
use Math::RiceMath::Uncertain::Uncertain qw(covariance_matrix);
our @EXPORT_OK = qw(monte_carlo);

# Scoped integer arithmetic wraps modulo 2^64 without conversion to floating point.
# Shifts outside this scope are logical, including for words with the top bit set.
sub _mul { my ( $a, $b ) = @_; use integer; return $a * $b }
sub _add { my ( $a, $b ) = @_; use integer; return $a + $b }

sub _rotate {
    my ( $word, $n ) = @_;
    return ( $word << $n ) | ( $word >> ( 64 - $n ) );
}

sub _rng_new {
    my ($seed) = @_;
    my @state;
    for ( 1 .. 4 ) {
        $seed = _add( $seed, unpack( q{Q>}, pack( q{H*}, q{9E3779B97F4A7C15} ) ) );
        my $z
            = _mul( $seed ^ ( $seed >> 30 ), unpack( q{Q>}, pack( q{H*}, q{BF58476D1CE4E5B9} ) ) );
        $z = _mul( $z ^ ( $z >> 27 ), unpack( q{Q>}, pack( q{H*}, q{94D049BB133111EB} ) ) );
        push @state, $z ^ ( $z >> 31 );
    }
    return { s => \@state, spare => undef };
}

sub _next {
    my ($rng)  = @_;
    my $s      = $rng->{s};
    my $result = _mul( _rotate( _mul( $s->[1], 5 ), 7 ), 9 );
    my $t      = $s->[1] << 17;
    $s->[2] ^= $s->[0];
    $s->[3] ^= $s->[1];
    $s->[1] ^= $s->[2];
    $s->[0] ^= $s->[3];
    $s->[2] ^= $t;
    $s->[3] = _rotate( $s->[3], 45 );
    return $result & ~0;
}
sub _uniform { my ($rng) = @_; return ( ( _next($rng) >> 11 ) + 1 ) / 9_007_199_254_740_992 }

sub _normal {
    my ($rng) = @_;
    if ( defined $rng->{spare} ) {
        my $z = $rng->{spare};
        $rng->{spare} = undef;
        return $z;
    }
    my $u1 = _uniform($rng);
    my $u2 = _uniform($rng);
    my $r  = sqrt( -2 * log($u1) );
    my $t  = 2 * ( 4 * atan2( 1, 1 ) ) * $u2;
    $rng->{spare} = $r * sin($t);
    return $r * cos($t);
}

# Rust total_cmp orders signed NaNs, infinities, and signed zero by float bits.
sub _total_key {
    my ($value) = @_;
    my $bytes   = pack q{d>}, $value;
    return ( ord( substr( $bytes, 0, 1 ) ) & 128 )
        ? ~$bytes
        : $bytes ^ ( pack q{C8}, 128, (0) x 7 );
}

sub _rank {
    my ( $samples, $per_mille ) = @_;
    use integer;
    return ( $samples * $per_mille + 999 ) / 1000 - 1;
}

sub monte_carlo {
    my ( $inputs, $f, $samples, $seed ) = @_;
    my $result = Math::RiceMath::Uncertain::McResult->new(
        samples => $samples,
        map { $_ => POSIX::nan() } qw(mean std_dev low high)
    );
    ## no critic (Subroutines::ProtectPrivateSubs) -- Reuse the crate-equivalent Cholesky factorization.
    my $lower
        = eval { Math::RiceMath::Uncertain::Uncertain::_cholesky( covariance_matrix($inputs) ) };
    return $result if !$lower || $samples == 0;
    my $rng = _rng_new($seed);
    my @ys;
    for ( 1 .. $samples ) {
        my @z = map { _normal($rng) } @{$inputs};
        my @x;
        for my $i ( 0 .. $#{$inputs} ) {
            my $offset = 0;
            for my $j ( 0 .. $i ) { $offset += $lower->[$i][$j] * $z[$j] }
            push @x, $inputs->[$i]->nominal() + $offset;
        }
        push @ys, $f->( \@x );
    }
    my $sum = 0;
    for my $y (@ys) { $sum += $y }
    $result->{mean} = $sum / $samples;
    my $squares = 0;
    for my $y (@ys) { $squares += ( $y - $result->{mean} ) * ( $y - $result->{mean} ) }
    $result->{std_dev} = $samples == 1 ? POSIX::nan() : sqrt( $squares / ( $samples - 1 ) );
    @ys = map { $_->[1] } sort { $a->[0] cmp $b->[0] } map { [ _total_key($_), $_ ] } @ys;
    $result->{low}  = $ys[ _rank( $samples, 25 ) ];
    $result->{high} = $ys[ _rank( $samples, 975 ) ];
    return $result;
}
## no critic (Modules::ProhibitMultiplePackages) -- The Rust module includes its result type.
package Math::RiceMath::Uncertain::McResult;
use strict;
use warnings;
sub new { my ( $class, %fields ) = @_; return bless \%fields, $class }

sub agrees_with {
    my ( $self, $linear, $rel_tol ) = @_;
    return abs( $linear->std_dev() - $self->{std_dev} ) <= $rel_tol * $self->{std_dev};
}

1;
__END__

=head1 NAME

Math::RiceMath::Uncertain::Mc - deterministic Monte Carlo propagation

=head1 SYNOPSIS

    use Math::RiceMath::Uncertain qw(Uncertain monte_carlo);
    my $r = monte_carlo([Uncertain->new(2, 0.3)], sub { 3 * $_[0][0] }, 1000, 7);

=head1 DESCRIPTION

C<monte_carlo(inputs, f, samples, seed)> accepts an array reference of uncertain
inputs, a callback receiving an array reference of draws, a nonnegative sample
count and an unsigned 64-bit seed. Draws preserve input correlations using the
existing Cholesky factorization. The stream is xoshiro256** with splitmix64 seeding
and Box-Muller normals. Requires 64-bit Perl integers; only core modules are used.
Host transcendental functions can differ slightly from Rust libm results.

C<Math::RiceMath::Uncertain::McResult-E<gt>new(%fields)> constructs a hash-based
summary with fields C<samples>, C<mean>, C<std_dev>, C<low>, C<high>. The spread
uses divisor C<samples - 1>; the quantiles use nearest ranks 2.5 and 97.5 percent.
C<agrees_with(linear, rel_tol)> compares spread with the given relative tolerance.
Zero samples or invalid covariance yield NaN summary fields without calling C<f>.
One sample yields NaN spread. Callback exceptions propagate unchanged.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
