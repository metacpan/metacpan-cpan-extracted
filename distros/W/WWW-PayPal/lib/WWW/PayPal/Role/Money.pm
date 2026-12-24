package WWW::PayPal::Role::Money;

# ABSTRACT: Normalisation of money values per currency

use Moo::Role;
use Carp qw( croak );

our $VERSION = '0.004';


# PayPal rejects decimals for these currencies (DECIMALS_NOT_SUPPORTED).
my %ZERO_DECIMAL = map { $_ => 1 } qw( HUF JPY TWD );

# Croaks from money() are about the caller's value: report them at the caller of
# the controller, not inside this distribution.
our @CARP_NOT = qw( WWW::PayPal::API::Orders WWW::PayPal::API::Plans );

# What a computed number may be off by before it counts as extra decimals.
my $TOLERANCE = 0.000001;

sub money {
    my ( $self, $value, $currency, $field ) = @_;
    my $what = defined $field ? 'money value of ' . $field : 'money value';
    # Strict on purpose: sprintf would turn '12,50' into 12.00 and 'abc' into
    # 0.00. Looks-like-number is too loose as well ('1e3', ' 12', 'Inf').
    croak $what . ' is not a decimal amount'
        unless defined $value && $value =~ /\A-?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\z/;
    my $format = $ZERO_DECIMAL{ uc($currency // '') } ? '%.0f' : '%.2f';
    my $amount = sprintf($format, $value);
    # The amounts built here (order, item, plan price) take no negative value.
    # A numeric -0.0 shows its sign only once formatted.
    croak $what . ' must not be negative' if $value =~ /\A-/ || $amount =~ /\A-/;
    croak $what . ' has more decimals than ' . uc($currency // '')
        . " has, round it first, e.g. sprintf('" . $format . "', ...)"
        if abs($amount - $value) > $TOLERANCE;
    return $amount;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::PayPal::Role::Money - Normalisation of money values per currency

=head1 VERSION

version 0.004

=head1 SYNOPSIS

    package WWW::PayPal::API::Plans;
    use Moo;

    with 'WWW::PayPal::Role::Money';

    my $value = $self->money( $args{price}, $args{currency} );

=head1 DESCRIPTION

Role for the API controllers that send money to PayPal. PayPal takes every
amount as a decimal string whose number of decimals belongs to the currency:
two for most currencies, none for C<HUF>, C<JPY> and C<TWD>. A price sent
unnormalised is rejected (C<DECIMALS_NOT_SUPPORTED>, C<AMOUNT_FORMAT_INVALID>).

=head2 money

    my $value = $self->money( '9.99', 'EUR' );               # 9.99
    my $yen   = $self->money( 1000,   'JPY' );               # 1000
    my $unit  = $self->money( '.50',  'EUR', 'unit_amount' );  # 0.50

Returns the value as a string with the decimals of its currency: two, or none
for C<HUF>, C<JPY> and C<TWD>. The optional third argument names the field in
error messages. Errors name the field, never the value, and are reported at the
line that called C<checkout> or C<create_monthly>.

The value must be a plain decimal amount: digits, optionally followed by a dot
and digits, or a dot and digits (C<.50>). Anything else (C<12,50>, C<abc>,
C<1e3>, C<5.>, C<+5>, a value with white space, C<Inf>, C<undef>) croaks with
C<is not a decimal amount> instead of being sent to PayPal as a wrong amount.

A negative value, C<-0> and a numeric C<-0.0> included, croaks with C<must not
be negative>.

The value is rounded to the decimals of its currency and sent if that changes
it by no more than 0.000001, which takes the floating point noise of a computed
number (C<0.1 + 0.2>, C<100.1 - 100>). Otherwise it croaks with C<has more
decimals than EUR has> (C<0.001> or C<1.005> for C<EUR>, C<1000.5> for C<JPY>,
C<19.9 * 1.19>): round such a price first, for example with
C<sprintf('%.2f', $value)>, the way your invoice does.

One kind of noise is not accepted: a leftover close to zero, as from
C<0.3 - 0.1 - 0.2>, is written by Perl in exponent form and croaks with C<is
not a decimal amount>. Round such a result before passing it.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-paypal/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
