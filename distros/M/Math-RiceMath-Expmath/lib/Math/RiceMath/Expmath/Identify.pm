package Math::RiceMath::Expmath::Identify;
use 5.020;
use strict;
use warnings;
use POSIX                         qw(isfinite);
use Exporter                      qw(import);
use Math::RiceMath::Expmath::Pslq qw(pslq);
our @EXPORT_OK = qw(find_poly identify_linear);

sub _f {
    my ($v) = @_;
    return $Math::RiceMath::Expmath::Pslq::F32 ? unpack( "f", pack "f", $v ) : 0.0 + $v;
}

sub _invalid {
    my ( $name, $reason ) = @_;
    return Math::RiceMath::Expmath::Error::InvalidInput->throw( name => $name, reason => $reason );
}

sub _no_value {
    my ($reason) = @_;
    return Math::RiceMath::Expmath::Error::NoValue->throw( reason => $reason );
}

sub _finite {
    my ( $name, $x ) = @_;
    _invalid( $name, "must be finite" ) if !isfinite($x);
    return;
}

sub find_poly {
    my ( $x, $max_coeff, $max_iter, $coeffs ) = @_;
    $x = _f($x);
    _finite( "x", $x );
    my $n = @{$coeffs};
    _invalid( "coeffs", "must have 2 to 8 entries" )
        if $n < 2 || $n > 8;
    _invalid( "max_coeff", "must be at least 1" ) if $max_coeff < 1;
    my @v = (1.0);
    for my $k ( 1 .. $n - 1 ) { push @v, _f( $v[-1] * $x ); }
    pslq( \@v, $max_coeff, $max_iter, $coeffs );
    my ($last_nonzero) = grep { $_ != 0 } reverse @{$coeffs};
    @{$coeffs} = map { -$_ } @{$coeffs} if defined $last_nonzero && $last_nonzero < 0;
    return;
}

sub identify_linear {
    my ( $x, $basis, $max_coeff, $max_iter, $coeffs ) = @_;
    $x = _f($x);
    _finite( "x", $x );
    _invalid( "basis", "must have 1 to 7 entries" )
        if @{$basis} < 1 || @{$basis} > 7;
    my @basis = map { _f($_) } @{$basis};
    for my $v (@basis) { _finite( "basis", $v ); }
    _invalid( "coeffs", "must have one entry per term" )
        if @{$coeffs} != @basis + 1;
    _invalid( "max_coeff", "must be at least 1" ) if $max_coeff < 1;
    pslq( [ $x, @basis ], $max_coeff, $max_iter, $coeffs );
    _no_value("the relation does not involve x")
        if $coeffs->[0] == 0;
    return;
}
1;
__END__
=head1 NAME

Math::RiceMath::Expmath::Identify - Polynomial and linear recognition

=head1 SYNOPSIS

    use Math::RiceMath::Expmath::Identify qw(find_poly);
    my @coeffs = (0) x 3;
    find_poly( sqrt(2), 100, 1000, \@coeffs );
    print "@coeffs\n";

=head1 DESCRIPTION

C<find_poly(x, max_coeff, max_iter, coeffs)> recognizes a polynomial root. C<identify_linear(x, basis, max_coeff, max_iter, coeffs)> recognizes a linear relation. See L<Math::RiceMath::Expmath> for output ordering, bounds and error classes.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
