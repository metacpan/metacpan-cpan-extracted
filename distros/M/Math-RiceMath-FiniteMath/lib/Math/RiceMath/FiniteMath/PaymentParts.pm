package Math::RiceMath::FiniteMath::PaymentParts;
use strict;
use warnings;
use POSIX                             qw(log1p expm1);
use Math::RiceMath::FiniteMath::Input qw(check_count check_finite check_positive check_rate value);
use Math::RiceMath::FiniteMath::Tvm   ();
use Exporter "import";
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(ipmt ppmt);

sub _div { my ( $p, $q ) = @_; return Math::RiceMath::FiniteMath::Tvm::div_ieee( $p, $q ) }

sub _check {
    my ( $rate, $per, $nper, $pv, $fv ) = @_;
    check_rate( "rate", $rate );
    check_positive( "nper", $nper );
    check_finite( "pv", $pv );
    check_finite( "fv", $fv );
    my $whole = Math::RiceMath::FiniteMath::Input::is_finite($per) && $per == int $per;
    Math::RiceMath::FiniteMath::Error::InvalidInput->throw(
        name   => "per",
        reason => "is outside its range"
    ) if !$whole;
    check_count( "per", $per, 1, 4294967295 );
    Math::RiceMath::FiniteMath::Error::InvalidInput->throw(
        name   => "per",
        reason => "must not exceed nper"
    ) if $per > $nper;
    return 1;
}

sub _short {
    my ( $rate, $per, $when ) = @_;
    return $rate == 0 || ( $when->variant eq "Begin" && $per == 1 );
}

sub ipmt {    ## no critic (Subroutines::ProhibitManyArgs) -- the Rust signature
    my ( $rate, $per, $nper, $pv, $fv, $when ) = @_;
    _check( $rate, $per, $nper, $pv, $fv );
    return value(0) if _short( $rate, $per, $when );
    my $lg = log1p($rate);
    my $x  = $nper * $lg;
    my $s  = ( $per - 1 ) * $lg;
    my ( $present, $future );
    if ( $rate > 0 ) {
        my $den = -expm1( -$x );
        my $e   = ( $per - 1 - $nper ) * $lg;
        $present = _div( -expm1($e),              $den );
        $future  = _div( exp($e) * -expm1( -$s ), $den );
    }
    else {
        my $den = expm1($x);
        $present = _div( exp($s) * expm1( ( $nper - ( $per - 1 ) ) * $lg ), $den );
        $future  = _div( expm1($s),                                         $den );
    }
    my $interest = $rate * ( $fv * $future - $pv * $present );
    return value( $when->variant eq "Begin" ? $interest / ( 1 + $rate ) : $interest );
}

sub _growth {
    my ( $base, $exponent ) = @_;
    my $growth = 1;
    while ( $exponent != 0 ) {
        $growth *= $base if $exponent % 2;
        $exponent = int( $exponent / 2 );
        $base *= $base if $exponent != 0;
    }
    return $growth;
}

sub ppmt {    ## no critic (Subroutines::ProhibitManyArgs) -- the Rust signature
    my ( $rate, $per, $nper, $pv, $fv, $when ) = @_;
    _check( $rate, $per, $nper, $pv, $fv );
    return Math::RiceMath::FiniteMath::Tvm::pmt( $rate, $nper, $pv, $fv, $when )
        if _short( $rate, $per, $when );
    my $lg = log1p($rate);
    my $x  = $nper * $lg;
    my ( $factor, $principal );
    if ( $rate > 0 ) {
        $factor = _div( $rate * exp( ( $per - 1 - $nper ) * $lg ), -expm1( -$x ) );
    }
    elsif ( ( 1 + $rate ) - 1 == $rate ) {
        my $growth  = _growth( 1 + $rate, $per - 1 );
        my $initial = _div( $rate, expm1($x) );
        $principal = ( -$pv * $initial ) * $growth - ( $fv * $initial ) * $growth;
    }
    else {
        $factor = _div( $rate * exp( ( $per - 1 ) * $lg ), expm1($x) );
    }
    $principal = -$pv * $factor - $fv * $factor if !defined $principal;
    return value( $when->variant eq "Begin" ? $principal / ( 1 + $rate ) : $principal );
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::PaymentParts - interest and principal of a payment

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::PaymentParts ();

=head1 DESCRIPTION

Interest and principal parts of a periodic payment. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
