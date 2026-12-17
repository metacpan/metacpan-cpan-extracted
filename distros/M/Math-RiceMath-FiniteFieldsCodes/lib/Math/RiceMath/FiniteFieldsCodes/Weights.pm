package Math::RiceMath::FiniteFieldsCodes::Weights;
use strict;
use warnings;
use Exporter qw(import);
use Math::BigInt;
use Math::RiceMath::FiniteFieldsCodes::Error;
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(weight_distribution krawtchouk macwilliams);
my $ERROR = 'Math::RiceMath::FiniteFieldsCodes::Error::';
my $I_MAX = Math::BigInt->new(2)->bpow(127)->bdec;
my $I_MIN = Math::BigInt->new(2)->bpow(127)->bneg;
my $U_MAX = Math::BigInt->new(2)->bpow(128)->bdec;

sub _invalid {
    my ( $name, $reason ) = @_;
    return ( $ERROR . 'InvalidInput' )->throw( name => $name, reason => $reason );
}

sub _room {
    my ( $out, $needed ) = @_;
    ( $ERROR . 'BufferTooSmall' )->throw( name => 'out', needed => $needed ) if @{$out} < $needed;
    return;
}

sub _fit {
    my ($v) = @_;
    return $v if $v->bcmp($I_MIN) >= 0 && $v->bcmp($I_MAX) <= 0;
    return ( $ERROR . 'Overflow' )->throw( reason => 'weight arithmetic' );
}

sub weight_distribution {
    my ( $field, $n, $k, $generator, $out ) = @_;
    my $p = $field->modulus;
    _invalid( 'n', 'must be in 1..=64' ) if $n < 1 || $n > 64;
    _invalid( 'k', 'must be in 1..=n' )  if $k < 1 || $k > $n;
    my $messages = 1;
    for ( 1 .. $k ) {
        $messages *= $p;
        _invalid( 'k', 'too many messages' ) if $messages > 1 << 24;
    }
    _invalid( 'generator', 'must have k*n entries below p' )
        if @{$generator} != $k * $n || grep { $_ >= $p } @{$generator};
    _room( $out, $n + 1 );
    @{$out} = (0) x @{$out};
    my @rows  = map { [ @{$generator}[ $_ * $n .. $_ * $n + $n - 1 ] ] } 0 .. $k - 1;
    my @digit = (0) x $k;
    my @word  = (0) x $n;
    for ( 1 .. $messages ) {
        $out->[ scalar grep {$_} @word ]++;
        for my $r ( 0 .. $k - 1 ) {
            $word[$_] = ( $word[$_] + $rows[$r][$_] ) % $p for 0 .. $n - 1;
            last if ++$digit[$r] < $p;
            $digit[$r] = 0;
        }
    }
    return;
}

sub _tables {
    my ( $q, $n ) = @_;
    _invalid( 'q', 'must be at least 2' ) if $q < 2;
    _invalid( 'n', 'must be at most 64' ) if $n > 64;
    my @c = ( [1] );
    for my $i ( 1 .. $n ) {
        $c[$i]
            = [ 1, ( map { $c[ $i - 1 ][ $_ - 1 ] + ( $c[ $i - 1 ][$_] // 0 ) } 1 .. $i - 1 ), 1 ];
    }
    return ( \@c, [ map { Math::BigInt->new( $q - 1 )->bpow($_) } 0 .. $n ] );
}

sub _kraw {
    my ( $n, $j, $x, $c, $pw ) = @_;
    my $sum = Math::BigInt->bzero;
    for my $s ( ( $j > $n - $x ? $j - ( $n - $x ) : 0 ) .. ( $j < $x ? $j : $x ) ) {
        my $term = _fit( $pw->[ $j - $s ]->copy->bmul( $c->[$x][$s] ) );
        $term = _fit( $term->bmul( $c->[ $n - $x ][ $j - $s ] ) );
        $sum  = _fit( $s % 2 ? $sum->bsub($term) : $sum->badd($term) );
    }
    return $sum;
}

sub krawtchouk {
    my ( $q, $n, $j, $x ) = @_;
    my @t = _tables( $q, $n );
    _invalid( $j > $n ? 'j' : 'x', 'must be at most n' ) if $j > $n || $x > $n;
    return _kraw( $n, $j, $x, @t );
}

sub macwilliams {
    my ( $q, $n, $k, $a, $out ) = @_;
    my @t     = _tables( $q, $n );
    my $total = Math::BigInt->bzero;
    my $size  = Math::BigInt->new($q)->bpow($k);
    $total->badd($_) for @{$a};
    _invalid( 'a', 'must be a distribution of size q^k' )
        if @{$a} != $n + 1 || $size->bcmp($U_MAX) > 0 || $total->bcmp($size) != 0;
    _room( $out, $n + 1 );
    _fit($size);
    @{$out} = (0) x @{$out};

    for my $j ( 0 .. $n ) {
        my $sum = Math::BigInt->bzero;
        $sum = _fit( $sum->badd( _fit( _kraw( $n, $j, $_, @t )->bmul( $a->[$_] ) ) ) ) for 0 .. $n;
        _invalid( 'a', 'must be a distribution of size q^k' )
            if $sum->is_neg || !$sum->copy->bmod($size)->is_zero;
        my $value = $sum->bdiv($size);
        ( $ERROR . 'Overflow' )->throw( reason => 'weight arithmetic' )
            if $value->bcmp( Math::BigInt->new(2)->bpow(64) ) >= 0;
        $out->[$j] = 0 + $value->bstr;
    }
    return;
}
1;

__END__

=head1 NAME

Math::RiceMath::FiniteFieldsCodes::Weights - Weight distribution, Krawtchouk values, MacWilliams transform

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::FiniteFieldsCodes::Weights qw(weight_distribution krawtchouk macwilliams);

See L<Math::RiceMath::FiniteFieldsCodes> for the call forms, limits and examples.

=head1 DESCRIPTION

Port of C<src/weights.rs>: C<weight_distribution(field, n, k, generator, out)>,
C<krawtchouk(q, n, j, x)> (a C<Math::BigInt>) and C<macwilliams(q, n, k, a, out)>.
Errors: C<InvalidInput>, C<BufferTooSmall>, C<Overflow>.


=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

MIT OR Apache-2.0

Copyright (c) Kevin J. Rice.

=cut
