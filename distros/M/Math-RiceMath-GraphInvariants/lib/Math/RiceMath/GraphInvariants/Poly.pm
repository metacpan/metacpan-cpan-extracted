package Math::RiceMath::GraphInvariants::Poly;
use strict;
use warnings;
use Exporter qw(import);
BEGIN { our @EXPORT_OK = qw(checked sum mul invalid); }
use Math::BigInt lib => 'FastCalc';
our $CACHE;
use Math::RiceMath::GraphInvariants::Error ();
## no critic (Modules::ProhibitMultiplePackages) -- result classes share the Rust poly module
my @LIMIT   = map { Math::BigInt->new(2)->bpow($_)->bdec->bstr } ( 127, 64, 128 );
my $MIN_MAG = Math::BigInt->new(2)->bpow(127)->bstr;

sub checked {
    my ( $v, $kind ) = @_;
    my $digits   = "$v";
    my $negative = $digits =~ s/\A-//xms;
    my $limit = !$kind ? ( $negative ? $MIN_MAG : $LIMIT[0] ) : $kind == 64 ? $LIMIT[1] : $LIMIT[2];
    Math::RiceMath::GraphInvariants::Error::NoValue->overflow
        if ( $kind && $negative )
        || length($digits) > length($limit)
        || ( length($digits) == length($limit) && $digits gt $limit );
    return $negative ? -int($digits) : int($digits) if length($digits) <= 18;
    return $v;
}

sub calculate {
    my ( $a, $b, $kind, $multiply ) = @_;
    if ($multiply) {
        return $b if $a == 1;
        if ( !ref $a && !ref $b && abs($a) * abs($b) <= 2**60 ) {
            use integer;
            return $a * $b;
        }
    }
    elsif ( !ref $a && !ref $b && abs($a) <= 2**60 && abs($b) <= 2**60 ) {
        use integer;
        return $a + $b;
    }
    my $key = $CACHE ? "$multiply;$a;$b;$kind" : q{};
    return $CACHE->{$key} if $CACHE && exists $CACHE->{$key};
    my $v = ref $a ? $a->copy : Math::BigInt->new("$a");
    $v = checked( $multiply ? $v->bmul($b) : $v->badd($b), $kind );
    $CACHE->{$key} = $v if $CACHE;
    return $v;
}
sub sum { my ( $a, $b, $kind ) = @_; return calculate( $a, $b, $kind, 0 ); }
sub mul { my ( $a, $b ) = @_; return calculate( $a, $b, 0, 1 ); }

sub invalid {
    my ($reason) = @_;
    return Math::RiceMath::GraphInvariants::Error::InvalidInput->throw(
        name   => 'c',
        reason => $reason
    );
}

package Math::RiceMath::GraphInvariants::IntPoly;
BEGIN { Math::RiceMath::GraphInvariants::Poly->import(qw(checked sum mul invalid)); }

sub new { my ( $c, %f ) = @_; return $c->from_coefficients( $f{coeffs} // [] ); }

sub from_coefficients {
    my ( $class, $c ) = @_;
    invalid('has more than MAX_VERTICES + 1 values') if @{$c} > 33;
    my @v = map { checked( Math::BigInt->new("$_"), 0 ) } @{$c};
    pop @v while @v > 1 && !$v[-1];
    @v = (0) if !@v;
    return bless { coeffs => \@v, len => scalar @v }, $class;
}

sub coefficients {
    my ($p) = @_;
    return [ map {"$_"} @{ $p->{coeffs} } ];
}

sub coefficient {
    my ( $self, $k ) = @_;
    return 0 if $k < 0 || $k >= $self->{len};
    return "$self->{coeffs}[$k]";
}
sub degree { my ($self) = @_; return $self->{len} - 1; }

sub evaluate {
    my ( $self, $x ) = @_;
    my $acc = 0;
    for my $c ( reverse @{ $self->{coeffs} } ) {
        $acc = sum( mul( $acc, $x ), $c, 0 );
    }
    return $acc;
}

package Math::RiceMath::GraphInvariants::TuttePoly;
BEGIN { Math::RiceMath::GraphInvariants::Poly->import(qw(checked sum mul invalid)); }

sub new {
    my ( $class, %field ) = @_;
    return $class->from_coefficients( $field{dx} // 0, $field{dy} // 0, $field{coeffs} // [0] );
}

sub from_coefficients {
    my ( $class, $dx, $dy, $c ) = @_;
    invalid('does not match the degrees')
        if $dx < 0 || $dy < 0 || $dx > 24 || $dy > 24 || @{$c} != ( $dx + 1 ) * ( $dy + 1 );
    my $self = bless { coeffs => [], dx => 0, dy => 0 }, $class;
    for my $i ( 0 .. $dx ) {
        for my $j ( 0 .. $dy ) { $self->add( $i, $j, $c->[ $i * ( $dy + 1 ) + $j ] ); }
    }
    return $self;
}

sub add {
    my ( $self, $i, $j, $v ) = @_;
    Math::RiceMath::GraphInvariants::Error::NoValue->overflow
        if $i < 0 || $j < 0 || $i > 24 || $j > 24;
    my $b   = checked( Math::BigInt->new("$v"), 64 );
    my $sum = sum( $self->{coeffs}[$i][$j] // 0, $b, 64 );
    $self->{coeffs}[$i][$j] = $sum;
    if ($sum) {
        $self->{dx} = $i if $i > $self->{dx};
        $self->{dy} = $j if $j > $self->{dy};
    }
    return;
}

sub coefficient {
    my ( $self, $i, $j ) = @_;
    return 0 if $i < 0 || $j < 0 || $i > $self->{dx} || $j > $self->{dy};
    return q{} . ( $self->{coeffs}[$i][$j] // 0 );
}
sub x_degree { my ($self) = @_; return $self->{dx}; }
sub y_degree { my ($self) = @_; return $self->{dy}; }

sub evaluate {
    my ( $self, $x, $y ) = @_;
    my $acc = 0;
    for my $i ( reverse 0 .. $self->{dx} ) {
        my $row = 0;
        for my $j ( reverse 0 .. $self->{dy} ) {
            $row = sum( mul( $row, $y ), $self->coefficient( $i, $j ), 0 );
        }
        $acc = sum( mul( $acc, $x ), $row, 0 );
    }
    return $acc;
}
1;
__END__

=head1 NAME

Math::RiceMath::GraphInvariants::Poly - Exact polynomial result classes

=head1 SYNOPSIS

    use Math::RiceMath::GraphInvariants::Poly ();

    my $poly = Math::RiceMath::GraphInvariants::IntPoly->from_coefficients( [ 1, 2, 1 ] );
    print $poly->evaluate(2), "\n";

=head1 DESCRIPTION

IntPoly (i128 C<coeffs>, C<len>, degree at most 32) trims trailing zeros via
C<new(coeffs =E<gt> ARRAY)> or C<from_coefficients(ARRAY)>.
C<coefficients> copies values; C<coefficient(k)> gives zero above C<degree>.
C<evaluate(x)> uses checked i128 Horner arithmetic.
TuttePoly has u64 C<coeffs>, C<dx>, C<dy>, each degree at most 24.
C<new(dx =E<gt> DX, dy =E<gt> DY, coeffs =E<gt> ARRAY)> /
C<from_coefficients(dx,dy,ARRAY)> accept row-major values, y fastest.
Read with C<coefficient(i,j)>, C<x_degree>, C<y_degree>, C<evaluate(x,y)>;
C<add(i,j,v)> checks u64 sums; evaluation checks i128 Horner steps; empty is zero.
Bad shapes throw InvalidInput named C<c>; overflow throws NoValue (core Math::BigInt).

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice. This software is available under MIT OR Apache-2.0.

=cut
