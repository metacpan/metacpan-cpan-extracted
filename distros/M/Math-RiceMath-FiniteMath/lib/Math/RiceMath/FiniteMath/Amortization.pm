package Math::RiceMath::FiniteMath::Amortization;

use strict;
use warnings;
use POSIX                             qw(log1p expm1);
use Math::RiceMath::FiniteMath::Input qw(check_rate check_finite check_count value);
use Exporter 'import';

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(schedule balance_after total_interest total_paid);

sub _check_loan {
    my ( $rate, $nper, $principal ) = @_;
    check_rate( 'rate', $rate );
    check_finite( 'principal', $principal );
    return check_count( 'nper', $nper, 1, 4_294_967_295 );
}

sub _payment {
    my ( $rate, $nper, $principal ) = @_;
    return $principal / $nper if $rate == 0;
    my $x = $nper * log1p($rate);
    return $principal * ( $rate / -expm1( -$x ) ) if $rate > 0;
    return $principal * ( exp($x) * ( $rate / expm1($x) ) );
}

sub _balance {
    my ( $rate, $nper, $principal, $k ) = @_;
    return 0          if $k == $nper;
    return $principal if $k == 0;
    my $remaining = $nper - $k;
    return $principal * ( $remaining / $nper ) if $rate == 0;
    my $l = log1p($rate);
    my $ratio
        = $rate > 0
        ? expm1( -( $remaining * $l ) ) / expm1( -( $nper * $l ) )
        : exp( $k * $l ) * ( expm1( $remaining * $l ) / expm1( $nper * $l ) );
    return $principal * $ratio;
}

sub schedule {
    my ( $rate, $nper, $principal ) = @_;
    _check_loan( $rate, $nper, $principal );
    my $payment = value( _payment( $rate, $nper, $principal ) );
    value( $rate * $principal );
    return Math::RiceMath::FiniteMath::Schedule->new(
        rate      => $rate,
        nper      => $nper,
        principal => $principal,
        payment   => $payment,
        completed => 0,
    );
}

sub balance_after {
    my ( $rate, $nper, $principal, $k ) = @_;
    _check_loan( $rate, $nper, $principal );
    check_count( 'k', $k, 0, $nper );
    return value( _balance( $rate, $nper, $principal, $k ) );
}

sub total_interest {
    my ( $rate, $nper, $principal ) = @_;
    _check_loan( $rate, $nper, $principal );
    return value( $nper * _payment( $rate, $nper, $principal ) - $principal );
}

sub total_paid {
    my ( $rate, $nper, $principal ) = @_;
    _check_loan( $rate, $nper, $principal );
    return value( $nper * _payment( $rate, $nper, $principal ) );
}

package Math::RiceMath::FiniteMath::Period;    ## no critic (Modules::ProhibitMultiplePackages) -- one file per Rust module

$Math::RiceMath::FiniteMath::Period::VERSION = 'v0.1.1';

sub new {
    my ( $class, %fields ) = @_;
    return bless {%fields}, $class;
}

package Math::RiceMath::FiniteMath::Schedule;    ## no critic (Modules::ProhibitMultiplePackages) -- one file per Rust module

$Math::RiceMath::FiniteMath::Schedule::VERSION = 'v0.1.1';

sub new {
    my ( $class, %fields ) = @_;
    return bless {%fields}, $class;
}

sub next {    ## no critic (Subroutines::ProhibitBuiltinHomonyms) -- matches the Rust iterator method
    my ($self) = @_;
    return if $self->{completed} == $self->{nper};
    my $previous = Math::RiceMath::FiniteMath::Amortization::_balance(    ## no critic (Subroutines::ProtectPrivateSubs) -- internal helper shared by the module and its iterator
        @{$self}{qw(rate nper principal completed)}
    );
    $self->{completed}++;
    my $interest = $self->{rate} * $previous;
    my $is_final = $self->{completed} == $self->{nper};
    return Math::RiceMath::FiniteMath::Period->new(
        number    => $self->{completed},
        payment   => $is_final ? $previous + $interest : $self->{payment},
        interest  => $interest,
        principal => $is_final ? $previous : $self->{payment} - $interest,
        balance   => Math::RiceMath::FiniteMath::Amortization::_balance(     ## no critic (Subroutines::ProtectPrivateSubs) -- internal helper shared by the module and its iterator
            @{$self}{qw(rate nper principal completed)}
        ),
    );
}

sub size_hint {
    my ($self) = @_;
    my $remaining = $self->{nper} - $self->{completed};
    return [ $remaining, $remaining ];
}

1;

__END__

=head1 NAME

Math::RiceMath::FiniteMath::Amortization - loan payments and balances

=head1 SYNOPSIS

    use Math::RiceMath::FiniteMath::Amortization ();

=head1 DESCRIPTION

Loan schedules, remaining balances and total payments. C<schedule> returns a C<Math::RiceMath::FiniteMath::Schedule>. Its C<next> method returns a C<Math::RiceMath::FiniteMath::Period> or undef. Each period has C<number>, C<payment>, C<interest>, C<principal> and C<balance> fields. C<size_hint> returns the lower and upper remaining counts. See L<Math::RiceMath::FiniteMath/FUNCTIONS> for call forms, input limits, results and examples. See L<Math::RiceMath::FiniteMath/ERRORS> for error classes, fields and methods.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright (c) 2026 Kevin J. Rice. MIT OR Apache-2.0.

=cut
