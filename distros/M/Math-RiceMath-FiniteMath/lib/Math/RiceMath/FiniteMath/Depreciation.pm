package Math::RiceMath::FiniteMath::Depreciation;
use strict;
use warnings;
use POSIX                             qw(log1p expm1);
use Math::RiceMath::FiniteMath::Error ();
use Math::RiceMath::FiniteMath::Input qw(check_count check_non_negative check_positive value);
use Exporter "import";
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(straight_line declining_balance double_declining_balance sum_of_years_digits);

sub _check_asset {
    my ( $cost, $salvage, $life ) = @_;
    check_positive( "cost", $cost );
    check_non_negative( "salvage", $salvage );
    Math::RiceMath::FiniteMath::Error::InvalidInput->throw(
        name   => "salvage",
        reason => "must not exceed cost"
    ) if $salvage > $cost;
    return check_count( "life", $life, 1, 4_294_967_295 );
}

sub straight_line {
    my ( $cost, $salvage, $life ) = @_;
    _check_asset( $cost, $salvage, $life );
    return value( ( $cost - $salvage ) / $life );
}

sub declining_balance {
    my ( $cost, $salvage, $life, $period ) = @_;
    _check_asset( $cost, $salvage, $life );
    check_count( "period", $period, 1, $life );
    return value( $period == 1 ? $cost : 0 ) if $salvage == 0;
    my $ratio = $salvage / $cost;
    my $log_ratio
        = $salvage > $cost / 2 ? log1p( ( $salvage - $cost ) / $cost )
        : $ratio == 0          ? log($salvage) - log($cost)
        :                        log($ratio);
    my $x = $log_ratio / $life;
    return value( $cost * exp( ( $period - 1 ) * $x ) * -expm1($x) );
}

sub double_declining_balance {
    my ( $cost, $salvage, $life, $period ) = @_;
    _check_asset( $cost, $salvage, $life );
    check_count( "period", $period, 1, $life );
    my $rate = 2 / $life;
    my ( $book, $depreciation ) = ( $cost, 0 );
    for ( 1 .. $period ) {
        my $remaining = $book - $salvage;
        return value(0) if $remaining <= 0;
        my $candidate = $book * $rate;
        $depreciation = $rate >= 1 || $candidate >= $remaining ? $remaining : $candidate;
        $book         = $book - $depreciation;
    }
    return value($depreciation);
}

sub sum_of_years_digits {
    my ( $cost, $salvage, $life, $period ) = @_;
    _check_asset( $cost, $salvage, $life );
    check_count( "period", $period, 1, $life );
    my $weight = ( ( $life - $period + 1 ) / $life ) * ( 2 / ( $life + 1 ) );
    return value( ( $cost - $salvage ) * $weight );
}
1;
__END__

=head1 NAME

Math::RiceMath::FiniteMath::Depreciation - depreciation without currency rounding

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Depreciation ();

=head1 DESCRIPTION

Straight-line, declining-balance and sum-of-years depreciation. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
