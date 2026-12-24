#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use WWW::PayPal;
use WWW::PayPal::API::Orders;
use WWW::PayPal::API::Plans;

# Offline only: create() is stubbed, nothing reaches PayPal.

my $pp = WWW::PayPal->new( client_id => 'test', secret => 'test', sandbox => 1 );

# A value that is no decimal amount is an error before anything is built.
# sprintf would turn '12,50' into 12.00 and 'abc' into 0.00.
my $money = $pp->orders;
for my $bad ( '12,50', 'abc', '', ' 12', '12 ', '1e3', 'Inf', 'NaN', '0x10', '1.', '5.', '+5', '+.5', '.', '--1', '1_000', "12\n" ) {
    my $shown = $bad;
    $shown =~ s/\n/\\n/g;
    eval { $money->money( $bad, 'EUR' ) };
    like $@, qr/not a decimal amount/, "money() rejects '$shown'";
}
eval { $money->money( undef, 'EUR' ) };
like $@, qr/not a decimal amount/, 'money() rejects undef';

is $money->money( '12.5', 'EUR' ), '12.50', 'a decimal string is accepted';
is $money->money( 12, 'EUR' ),     '12.00', 'an integer is accepted';
is $money->money( 9.95, 'EUR' ),   '9.95',  'a number is accepted';
# PayPal takes no negative amount anywhere money() is used.
for my $negative ( '-3.5', -1, '-0', '-0.00' ) {
    eval { $money->money( $negative, 'EUR' ) };
    like $@, qr/must not be negative/, "money() rejects '$negative'";
}

# More decimals than the currency has would be rounded away: an error.
for my $case ( [ '0.001', 'EUR' ], [ '1.005', 'EUR' ], [ 1.005, 'EUR' ], [ '1000.5', 'JPY' ],
    [ '0.5', 'HUF' ], [ '9.999', 'USD' ], [ 19.9 * 1.19, 'EUR' ] )
{
    my ( $value, $currency ) = @$case;
    eval { $money->money( $value, $currency ) };
    like $@, qr/more decimals than $currency has/, "money() rejects $value $currency";
}

is $money->money( '1.500', 'EUR' ),   '1.50', 'trailing zeros are no extra decimals';
is $money->money( '100.00', 'JPY' ),  '100',  'trailing zeros of a zero-decimals currency';
is $money->money( '0007.10', 'EUR' ), '7.10', 'leading zeros are accepted';
is $money->money( 0, 'EUR' ),         '0.00', 'zero is accepted';

# A value within 0.000001 of what is sent is accepted: that takes the floating
# point noise of computed numbers, whatever the NV type of this perl is.
is $money->money( 0.1 + 0.2, 'EUR' ), '0.30', 'the noise of 0.1+0.2 is ignored';
is $money->money( 1.1 * 3,   'EUR' ), '3.30', 'the noise of 1.1*3 is ignored';
my $sum = 0;
$sum += 0.1 for 1 .. 10;
is $money->money( $sum, 'EUR' ), '1.00', 'the noise of a short sum is ignored';
is $money->money( '0.30000000000000004', 'EUR' ), '0.30', 'the same for a string';
is $money->money( 100.1 - 100, 'EUR' ), '0.10', 'the noise of 100.1-100 is ignored';
$sum = 0;
$sum += 0.1 for 1 .. 1000;
is $money->money( $sum, 'EUR' ), '100.00', 'the noise of a long sum is ignored';
is $money->money( '1.0000001', 'EUR' ), '1.00', 'a difference below 0.000001 is ignored';
eval { $money->money( '1.00001', 'EUR' ) };
like $@, qr/more decimals than EUR has/, 'a difference above 0.000001 is not';

is $money->money( '.50', 'EUR' ), '0.50', 'a leading dot is accepted';
eval { $money->money( '-.5', 'EUR' ) };
like $@, qr/must not be negative/, "money() rejects '-.5'";

# TWD has no decimals either.
is $money->money( '100.00', 'TWD' ), '100', 'TWD is sent without decimals';
eval { $money->money( '10.5', 'TWD' ) };
like $@, qr/more decimals than TWD has, round it first, e\.g\. sprintf\('%\.0f', \.\.\.\)/,
    'money() rejects TWD decimals';

# A numeric negative zero must not go out as "-0.00".
my $negative_zero = unpack 'd>', "\x80" . ( "\0" x 7 );
for my $currency ( 'EUR', 'JPY' ) {
    my $got = eval { $money->money( $negative_zero, $currency ) };
    is $got, undef, "numeric -0.0 is not sent ($currency)";
    like $@, qr/must not be negative/, "numeric -0.0 is negative ($currency)";
}
is $money->money( '1000', 'JPY' ), '1000',  'a zero-decimals currency stays without decimals';

# Through the public API: nothing is sent for a bad amount.
my $sent = 0;
{
    no warnings 'redefine';
    local *WWW::PayPal::API::Orders::create = sub { $sent++; return 1 };
    local *WWW::PayPal::API::Plans::create  = sub { $sent++; return 1 };

    my %base = ( currency => 'EUR', return_url => 'https://e.example/r', cancel_url => 'https://e.example/c' );

    eval { $pp->orders->checkout( %base, amount => '12,50' ) };
    like $@, qr/not a decimal amount/, 'checkout dies for an amount of 12,50';

    eval { $pp->orders->checkout( %base, amount => '10.00',
        items => [ { name => 'a', unit_amount => 'abc' } ] ) };
    like $@, qr/not a decimal amount/, 'checkout dies for an item amount that is no number';

    eval { $pp->plans->create_monthly( product_id => 'P1', name => 'M', price => '9,99', currency => 'EUR' ) };
    like $@, qr/not a decimal amount/, 'create_monthly dies for a price of 9,99';

    eval { $pp->orders->checkout( %base, amount => '1.005' ) };
    like $@, qr/more decimals/, 'checkout dies for an amount with three decimals';

    eval { $pp->orders->checkout( %base, amount => -5 ) };
    like $@, qr/must not be negative/, 'checkout dies for a negative amount';

    eval { $pp->plans->create_monthly( product_id => 'P1', name => 'M', price => '0.001', currency => 'EUR' ) };
    like $@, qr/more decimals/, 'create_monthly dies for a price of 0.001';

    # The message names the field, not the value, and points at the caller.
    my %plan = ( product_id => 'P1', name => 'M', currency => 'EUR' );
    my @calls = (
        [ 'amount', sub { $pp->orders->checkout( %base, amount => '7.125' ) } ],
        [ 'unit_amount of item 2', sub { $pp->orders->checkout( %base, amount => 2,
            items => [ { name => 'a', unit_amount => 1 }, { name => 'b', unit_amount => '7.125' } ] ) } ],
        [ 'price of item 1', sub { $pp->orders->checkout( %base, amount => 2,
            items => [ { name => 'a', price => '7.125' } ] ) } ],
        [ 'price', sub { $pp->plans->create_monthly( %plan, price => '7.125' ) } ],
    );
    for my $call (@calls) {
        my ( $field, $code ) = @$call;
        eval { $code->() };
        like $@, qr/money value of $field has more decimals than EUR has, round it first, e\.g\. sprintf\('%\.2f', \.\.\.\)/,
            "the message names $field";
        unlike $@, qr/7\.125/, "the value of $field is not named";
    }

    for my $bad ( '7,125', -7, '7.125' ) {
        eval { $pp->orders->checkout( %base, amount => $bad ) }; my $line = __LINE__;
        like $@, qr/\Q at ${\ __FILE__ } line $line\E\b/, "the error for '$bad' is reported at the caller";
        eval { $pp->plans->create_monthly( %plan, price => $bad ) }; $line = __LINE__;
        like $@, qr/\Q at ${\ __FILE__ } line $line\E\b/, "create_monthly reports the caller for '$bad'";
    }

    is $sent, 0, 'no request was made for any of them';
}

done_testing;
