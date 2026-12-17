package Math::RiceMath::FiniteMath::PeriodsRate;
use strict;
use warnings;
use POSIX                                 qw(log1p expm1);
use Math::RiceMath::FiniteMath::Input     qw(check_rate check_positive check_finite value);
use Math::RiceMath::FiniteMath::Tvm       ();
use Math::RiceMath::FiniteMath::CashFlows ();
use Exporter "import";
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(nper rate);

my $E = "Math::RiceMath::FiniteMath::Error";

sub nper {
    my ( $rate, $pmt, $pv, $fv, $when ) = @_;
    check_rate( "rate", $rate );
    check_finite( "pmt", $pmt );
    check_finite( "pv",  $pv );
    check_finite( "fv",  $fv );
    return value( Math::RiceMath::FiniteMath::Tvm::div_ieee( -( $fv + $pv ), $pmt ) ) if $rate == 0;
    my $den = $pmt * ( 1 + $rate * $when->factor ) + $pv * $rate;
    "${E}::NoValue"->throw( reason => "the period formula has a zero denominator" )
        if $den == 0;
    my $arg = -$rate * ( $fv + $pv ) / $den;
    "${E}::NoValue"->throw( reason => "the period formula has no real logarithm" )
        if $arg <= -1;
    return value( log1p($arg) / log1p($rate) );
}

sub rate {
    my ( $nper, $pmt, $pv, $fv, $when ) = @_;
    check_positive( "nper", $nper );
    check_finite( "pmt", $pmt );
    check_finite( "pv",  $pv );
    check_finite( "fv",  $fv );
    my $f = sub {
        my ($r) = @_;
        my $x   = $nper * log1p($r);
        my $ann = $r == 0 ? $nper : expm1($x) / $r;
        return $fv + $pv * exp($x) + $pmt * ( 1 + $r * $when->factor ) * $ann;
    };
    my $f0 = $f->(0);
    return value(0) if $f0 == 0;
    my $best;
    for my $sign ( 1, -1 ) {

        # Reuse the same grid and Illinois refinement as irr.
        ## no critic (Subroutines::ProtectPrivateSubs) -- share the internal root solver with irr
        my $r = Math::RiceMath::FiniteMath::CashFlows::_search( $f, $f0, $sign );
        $best = $r if defined $r && ( !defined $best || abs($r) < abs($best) );
    }
    "${E}::NoSolution"->throw( reason => "the equation has no sign change on the search grid" )
        if !defined $best;
    return value($best);
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::PeriodsRate - number of periods and rate

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::PeriodsRate ();

=head1 DESCRIPTION

The number of periods or interest rate of a loan or savings plan. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
