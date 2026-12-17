package Math::RiceMath::FiniteMath::Tvm;
use strict;
use warnings;
use POSIX qw(log1p expm1);
use Math::RiceMath::FiniteMath::Input
    qw(check_rate check_non_negative check_positive check_finite value);
use Exporter "import";
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(fv pv pmt);

# IEEE division: Perl dies on a zero divisor, Rust gives inf or nan.
sub div_ieee {
    my ( $p, $q ) = @_;
    return $p / $q           if $q != 0;
    return 9**9**9 / 9**9**9 if $p == 0 || $p != $p;
    return ( $p < 0 ) != ( sprintf( "%g", $q ) =~ m{\A-}msx ) ? -9**9**9 : 9**9**9;
}

sub fv {
    my ( $rate, $nper, $pmt, $pv, $when ) = @_;
    check_rate( "rate", $rate );
    check_non_negative( "nper", $nper );
    check_finite( "pmt", $pmt );
    check_finite( "pv",  $pv );
    return value( -( $pv + $pmt * $nper ) ) if $rate == 0;
    my $c = 1 + $rate * $when->factor;
    my $x = $nper * log1p($rate);
    return value( -( $pv * exp($x) + $pmt * $c * ( expm1($x) / $rate ) ) );
}

sub pv {
    my ( $rate, $nper, $pmt, $fv, $when ) = @_;
    check_rate( "rate", $rate );
    check_non_negative( "nper", $nper );
    check_finite( "pmt", $pmt );
    check_finite( "fv",  $fv );
    return value( -( $fv + $pmt * $nper ) ) if $rate == 0;
    my $c = 1 + $rate * $when->factor;
    my $x = $nper * log1p($rate);
    return value( -( $fv * exp( -$x ) ) + $pmt * $c * ( expm1( -$x ) / $rate ) ) if $x > 0;
    return value( div_ieee( -( $fv + $pmt * $c * ( expm1($x) / $rate ) ), exp($x) ) );
}

sub pmt {
    my ( $rate, $nper, $pv, $fv, $when ) = @_;
    check_rate( "rate", $rate );
    check_positive( "nper", $nper );
    check_finite( "pv", $pv );
    check_finite( "fv", $fv );
    return value( div_ieee( -( $fv + $pv ), $nper ) ) if $rate == 0;
    my $c = 1 + $rate * $when->factor;
    my $x = $nper * log1p($rate);
    return value( div_ieee( -( $fv * exp( -$x ) + $pv ) * $rate, $c * -expm1( -$x ) ) ) if $x > 0;
    return value( div_ieee( -( $fv + $pv * exp($x) ) * $rate,    $c * expm1($x) ) );
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::Tvm - time value of money

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Tvm ();

=head1 DESCRIPTION

Future values, present values and periodic payments with cash-flow signs. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
