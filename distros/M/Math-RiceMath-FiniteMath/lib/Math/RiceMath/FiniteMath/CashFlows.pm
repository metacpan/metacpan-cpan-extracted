package Math::RiceMath::FiniteMath::CashFlows;
use strict;
use warnings;
use POSIX                             qw(log1p expm1);
use Math::RiceMath::FiniteMath::Input qw(check_rate check_values is_finite value);
use Exporter "import";
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(npv irr mirr);

sub npv {
    my ( $rate, $values ) = @_;
    check_rate( "rate", $rate );
    check_values( "values", $values, 1 );
    my $log_rate = log1p($rate);
    my ( $sum, $correction ) = ( 0, 0 );
    for my $t ( 0 .. $#{$values} ) {
        next if $values->[$t] == 0;
        my $term = $values->[$t] * exp( -$t * $log_rate );
        my $next = $sum + $term;
        $correction
            += abs($sum) >= abs($term) ? ( $sum - $next ) + $term : ( $term - $next ) + $sum;
        $sum = $next;
    }
    return value( $sum + $correction );
}

sub _signs {
    my ($values) = @_;
    return 1 if ( grep { $_ > 0 } @{$values} ) && ( grep { $_ < 0 } @{$values} );
    return Math::RiceMath::FiniteMath::Error::NoSolution->throw(
        reason => "cash flows must contain both positive and negative values" );
}

sub _log {
    my ($v) = @_;
    return $v == 0 ? -POSIX::HUGE_VAL() : log($v);
}

sub mirr {
    my ( $values, $finance_rate, $reinvest_rate ) = @_;
    check_values( "values", $values, 2 );
    check_rate( "finance_rate",  $finance_rate );
    check_rate( "reinvest_rate", $reinvest_rate );
    _signs($values);
    my ( $fl, $rl ) = ( log1p($finance_rate), log1p($reinvest_rate) );
    my ( $positive, $negative ) = ( 0, 0 );
    for my $t ( 0 .. $#{$values} ) {
        my $v = $values->[$t];
        $positive += $v * exp( -$t * $rl ) if $v > 0;
        $negative -= $v * exp( -$t * $fl ) if $v < 0;
    }
    return value( expm1( ( _log($positive) - _log($negative) ) / $#{$values} + $rl ) );
}

sub _refine {    ## no critic (Subroutines::ProhibitManyArgs) -- callback plus bracket and endpoint residuals
    my ( $f, $lo, $hi, $fa, $fb ) = @_;
    my ( $side, $previous_width ) = ( 0, $hi - $lo );
    for my $step ( 1 .. 4000 ) {
        my $magnitude = abs($lo) > abs($hi) ? abs($lo) : abs($hi);
        last if $hi - $lo <= 4 * 2**-52 * $magnitude;
        my $mid = $lo + ( $hi - $lo ) * 0.5;
        last if $mid <= $lo || $mid >= $hi;
        my $secant = ( $lo * $fb - $hi * $fa ) / ( $fb - $fa );
        my $x      = $secant > $lo && $secant < $hi ? $secant : $mid;
        if ( $step % 3 == 0 ) {
            $x              = $mid if $hi - $lo > $previous_width * 0.5;
            $previous_width = $hi - $lo;
        }
        my $fx = $f->($x);
        return $x if $fx == 0 || $fx != $fx;
        if ( ( $fx < 0 ) == ( $fa < 0 ) ) {
            ( $lo, $fa ) = ( $x, $fx );
            $fb *= 0.5 if $side == -1;
            $side = -1;
        }
        else {
            ( $hi, $fb ) = ( $x, $fx );
            $fa *= 0.5 if $side == 1;
            $side = 1;
        }
    }
    return abs($fa) <= abs($fb) ? $lo : $hi;
}

sub _search {
    my ( $f, $f0, $sign ) = @_;
    my $limit = $sign > 0 ? 14 : 40;
    my ( $previous, $fp ) = ( 0, $f0 );
    for ( my $u = 1e-3; $u <= $limit * 1.25; $u *= 1.25 ) {
        my $r = expm1( $sign * ( $u < $limit ? $u : $limit ) );
        last if $r <= -1;
        my $fr = $f->($r);
        return $r if $fr == 0;
        if ( is_finite($fr) && is_finite($fp) && ( $fr < 0 ) != ( $fp < 0 ) ) {
            return _refine( $f, $previous, $r,        $fp, $fr ) if $previous < $r;
            return _refine( $f, $r,        $previous, $fr, $fp );
        }
        last if $u >= $limit;
        ( $previous, $fp ) = ( $r, $fr );
    }
    return;
}

sub irr {
    my ($values) = @_;
    check_values( "values", $values, 2 );
    _signs($values);
    my $f = sub {
        my ($r) = @_;
        my $v = eval { npv( $r, $values ) };
        return defined $v ? $v : POSIX::nan(0);
    };
    my $f0 = $f->(0);
    return 0 if $f0 == 0;
    my ( $pos, $neg ) = ( _search( $f, $f0, 1 ), _search( $f, $f0, -1 ) );
    return value($pos) if defined $pos && ( !defined $neg || abs($pos) <= abs($neg) );
    return value($neg) if defined $neg;
    return Math::RiceMath::FiniteMath::Error::NoSolution->throw(
        reason => "the cash flows have no root on the search grid" );
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::CashFlows - net present value and rates of return

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::CashFlows ();

=head1 DESCRIPTION

Net present value and internal rates of return for periodic cash flows. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
