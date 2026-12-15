package Math::RiceMath::Sequences::EulerTransform;

use strict;
use warnings;
use Exporter 'import';
use Math::BigInt;
use Math::RiceMath::Sequences::Error ();
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(euler_transform inverse_euler_transform);
my $MIN = Math::BigInt->new(2)->bpow(127)->bneg;
my $MAX = $MIN->copy->bneg->bdec;

sub _check {
    my ($v) = @_;
    Math::RiceMath::Sequences::Error::Overflow->throw(
        reason => 'Euler transform intermediate does not fit i128' )
        if $v->bcmp($MIN) < 0 || $v->bcmp($MAX) > 0;
    return $v;
}

sub _accumulate {
    my ( $sum, $a, $b, $subtract ) = @_;
    my $p = _check( Math::BigInt->new("$a")->bmul($b) );
    return _check( $subtract ? $sum->bsub($p) : $sum->badd($p) );
}

sub _buffers {
    my ( $a, $out, $work ) = @_;
    for my $pair ( [ 'out', $out ], [ 'work', $work ] ) {
        Math::RiceMath::Sequences::Error::InvalidInput->throw(
            name   => $pair->[0],
            reason => 'buffer too short'
        ) if @{ $pair->[1] } < @{$a};
    }
    return;
}

sub _mu {
    my ($n) = @_;
    my $sign = 1;
    for ( my $p = 2; $p * $p <= $n; $p++ ) {
        next if $n % $p;
        $n /= $p;
        return 0 if $n % $p == 0;
        $sign = -$sign;
    }
    return $n > 1 ? -$sign : $sign;
}

sub euler_transform {
    my ( $a, $out, $work ) = @_;
    _buffers( $a, $out, $work );
    for my $k ( 1 .. @{$a} ) {
        my $sum = Math::BigInt->bzero;
        for my $d ( 1 .. $k ) { _accumulate( $sum, $d, $a->[ $d - 1 ], 0 ) if $k % $d == 0 }
        $work->[ $k - 1 ] = $sum->bstr;
    }
    for my $n ( 1 .. @{$a} ) {
        my $sum = Math::BigInt->new( $work->[ $n - 1 ] );
        for my $k ( 1 .. $n - 1 ) {
            _accumulate( $sum, $work->[ $k - 1 ], $out->[ $n - $k - 1 ], 0 );
        }
        $out->[ $n - 1 ] = $sum->btdiv($n)->bstr;
    }
    return;
}

sub inverse_euler_transform {
    my ( $b, $out, $work ) = @_;
    _buffers( $b, $out, $work );
    for my $n ( 1 .. @{$b} ) {
        my $sum = _check( Math::BigInt->new($n)->bmul( $b->[ $n - 1 ] ) );
        for my $k ( 1 .. $n - 1 ) { _accumulate( $sum, $work->[ $k - 1 ], $b->[ $n - $k - 1 ], 1 ) }
        $work->[ $n - 1 ] = $sum->bstr;
    }
    for my $n ( 1 .. @{$b} ) {
        my $sum = Math::BigInt->bzero;
        for my $d ( 1 .. $n ) {
            next if $n % $d;
            my $sign = _mu( $n / $d );
            _accumulate( $sum, $sign, $work->[ $d - 1 ], 0 ) if $sign;
        }
        $out->[ $n - 1 ] = $sum->btdiv($n)->bstr;
    }
    return;
}
1;

__END__

=head1 NAME

Math::RiceMath::Sequences::EulerTransform - Euler product transforms

=head1 SYNOPSIS

    use Math::RiceMath::Sequences::EulerTransform ();
    my @out = (0) x 4;
    my @work = (0) x 4;
    Math::RiceMath::Sequences::EulerTransform::euler_transform( [ 1, 1, 1, 1 ], \@out, \@work );
    print join( q{ }, @out ), "\n";

=head1 DESCRIPTION

This module provides Euler product transforms.
See L<Math::RiceMath::Sequences> for input domains, results and error rules.

=head1 FUNCTIONS

C<euler_transform(a, out, work)> computes coefficients of the Euler product with exponents C<a>. C<inverse_euler_transform(b, out, work)> recovers them. Arguments are disjoint array references of signed i128 integers, indexed from one mathematically. C<out> then C<work> must be at least the input length, or C<InvalidInput> names the short buffer. Empty input succeeds; tails stay unchanged. Outputs are exact decimal strings. Each product, negation, sum or subtraction is checked in Rust order against signed i128; C<Overflow> can occur before cancellation. Division truncates toward zero.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

=cut
