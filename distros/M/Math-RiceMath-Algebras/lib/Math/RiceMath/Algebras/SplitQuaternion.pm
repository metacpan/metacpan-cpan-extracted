package Math::RiceMath::Algebras::SplitQuaternion;
use 5.020;
use strict;
use warnings;
use Exporter                         qw(import);
use Math::RiceMath::Algebras::Error  qw(invalid);
use Math::RiceMath::Algebras::Scalar qw(scalar_type);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(split_quaternion_to_matrix split_quaternion_from_matrix split_quaternion_kind);

sub _quad {
    my ( $name, $q, $type ) = @_;
    invalid( $name, 'the length must be the dimension of the signature' )->throw
        if ref $q ne 'ARRAY' || @{$q} != 4;
    for my $v ( @{$q} ) {
        invalid( $name, 'a coefficient is NaN or infinite' )->throw if !$type->is_valid($v);
    }
    return @{$q};
}

sub split_quaternion_to_matrix {
    my ( $q, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $real, $elliptic, $hyperbolic, $mixed ) = _quad( 'q', $q, $type );
    my @out;
    push @out, $type->add( $real,     $mixed );
    push @out, $type->add( $elliptic, $hyperbolic );
    push @out, $type->sub_( $hyperbolic, $elliptic );
    push @out, $type->sub_( $real,       $mixed );
    return \@out;
}

sub split_quaternion_from_matrix {
    my ( $m, $type ) = @_;
    $type //= scalar_type('f64');
    my ( $a, $b, $c, $d ) = _quad( 'm', $m, $type );
    my $half = $type->constant('half');
    my @out;
    push @out, $type->mul( $type->add( $a, $d ),  $half );
    push @out, $type->mul( $type->sub_( $b, $c ), $half );
    push @out, $type->mul( $type->add( $b, $c ),  $half );
    push @out, $type->mul( $type->sub_( $a, $d ), $half );
    return \@out;
}

sub split_quaternion_kind {
    my ( $q, $type ) = @_;
    $type //= scalar_type('f64');
    my ( undef, $elliptic, $hyperbolic, $mixed ) = _quad( 'q', $q, $type );
    my $positive = $type->mul( $elliptic,   $elliptic );
    my $negative = $type->mul( $hyperbolic, $hyperbolic );
    my $square   = $type->mul( $mixed,      $mixed );
    my $norm     = $type->sub_( $type->sub_( $positive, $negative ), $square );
    return $norm > 0 ? 1 : $norm < 0 ? -1 : 0;
}
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::SplitQuaternion - split-quaternion matrix form and kind

=head1 SYNOPSIS

    use Math::RiceMath::Algebras::SplitQuaternion qw(split_quaternion_kind); print split_quaternion_kind( [ 0, 1, 0, 0 ] ), "\n";

=head1 DESCRIPTION

Each function takes a four-coefficient array reference and an optional C<scalar_type> object (default f64). Overflow throws C<NoValue>; a wrong length or a NaN or infinite coefficient throws C<InvalidInput>. C<split_quaternion_to_matrix($q)> returns the row-major 2x2 matrix C<[r+m, e+h, h-e, r-m]>. C<split_quaternion_from_matrix($m)> reverses it and needs a float type. C<split_quaternion_kind($q)> returns the sign of C<e*e - h*h - m*m>: 1 elliptic, -1 hyperbolic, 0 parabolic.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
