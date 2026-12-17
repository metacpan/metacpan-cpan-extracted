package Math::RiceMath::FiniteMath::Annuity;
use strict;
use warnings;
use POSIX qw(log1p expm1);
use Math::RiceMath::FiniteMath::Input
    qw(check_rate check_non_negative check_positive check_finite value);
use Exporter "import";
our $VERSION = 'v0.1.2';
our @EXPORT_OK
    = qw(annuity_pv annuity_fv growing_annuity_pv perpetuity growing_perpetuity sinking_fund_payment);

sub _check {
    my ( $rate, $nper, $payment ) = @_;
    check_rate( "rate", $rate );
    check_non_negative( "nper", $nper );
    return check_finite( "payment", $payment );
}

sub annuity_pv {
    my ( $rate, $nper, $payment, $when ) = @_;
    _check( $rate, $nper, $payment );
    return value( $payment * $nper ) if $rate == 0;
    my $c = 1 + $rate * $when->factor;
    return value( $payment * $c * ( -expm1( -$nper * log1p($rate) ) / $rate ) );
}

sub annuity_fv {
    my ( $rate, $nper, $payment, $when ) = @_;
    _check( $rate, $nper, $payment );
    return value( $payment * $nper ) if $rate == 0;
    my $c = 1 + $rate * $when->factor;
    return value( $payment * $c * ( expm1( $nper * log1p($rate) ) / $rate ) );
}

sub growing_annuity_pv {
    my ( $rate, $growth, $nper, $payment ) = @_;
    check_rate( "rate",   $rate );
    check_rate( "growth", $growth );
    check_non_negative( "nper", $nper );
    check_finite( "payment", $payment );
    return value( $payment * $nper / ( 1 + $rate ) ) if $rate == $growth;
    my $d = log1p( ( $growth - $rate ) / ( 1 + $rate ) );
    return value( $payment * -expm1( $nper * $d ) / ( $rate - $growth ) );
}

sub perpetuity {
    my ( $rate, $payment, $when ) = @_;
    check_rate( "rate", $rate );
    check_finite( "payment", $payment );
    Math::RiceMath::FiniteMath::Error::NoValue->throw(
        reason => "perpetuity requires a positive rate" )
        if $rate <= 0;
    return value( $payment * ( 1 + $rate * $when->factor ) / $rate );
}

sub growing_perpetuity {
    my ( $rate, $growth, $payment ) = @_;
    check_rate( "rate",   $rate );
    check_rate( "growth", $growth );
    check_finite( "payment", $payment );
    Math::RiceMath::FiniteMath::Error::NoValue->throw(
        reason => "rate must exceed growth for a growing perpetuity" )
        if $rate <= $growth;
    return value( $payment / ( $rate - $growth ) );
}

sub sinking_fund_payment {
    my ( $rate, $nper, $future_value, $when ) = @_;
    check_rate( "rate", $rate );
    check_positive( "nper", $nper );
    check_finite( "future_value", $future_value );
    return value( $future_value / $nper ) if $rate == 0;
    my $c = 1 + $rate * $when->factor;
    my $x = $nper * log1p($rate);
    return value( $future_value * exp( -$x ) * $rate / ( $c * -expm1( -$x ) ) ) if $x > 0;
    return value( $future_value * $rate / ( $c * expm1($x) ) );
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::Annuity - annuities and perpetuities

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Annuity ();

=head1 DESCRIPTION

Present values, future values and payments for annuities and perpetuities. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
