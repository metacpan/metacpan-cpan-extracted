#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use WWW::PayPal;
use WWW::PayPal::API::Orders;

# Offline only: create() is stubbed, nothing reaches PayPal.

my $pp = WWW::PayPal->new( client_id => 'test', secret => 'test', sandbox => 1 );

my %sent;
no warnings 'redefine';
local *WWW::PayPal::API::Orders::create = sub { my ($self, %a) = @_; %sent = %a; return 1 };

my %base = ( return_url => 'https://e.example/r', cancel_url => 'https://e.example/c' );

$pp->orders->checkout( %base, amount => 19.9, currency => 'EUR',
    items => [ { name => 'a', unit_amount => 9.95, quantity => 2 } ] );
my $pu = $sent{purchase_units}[0];
is $pu->{amount}{value}, '19.90', 'EUR amount is a two-decimal string';
is $pu->{amount}{breakdown}{item_total}{value}, '19.90', 'EUR item_total two decimals';
is $pu->{items}[0]{unit_amount}{value}, '9.95', 'EUR unit_amount two decimals';

$pp->orders->checkout( %base, amount => 1000, currency => 'JPY',
    items => [ { name => 'a', unit_amount => 1000, quantity => 1 } ] );
$pu = $sent{purchase_units}[0];
is $pu->{amount}{value}, '1000', 'JPY amount has no decimals';
is $pu->{amount}{breakdown}{item_total}{value}, '1000', 'JPY item_total has no decimals';
is $pu->{items}[0]{unit_amount}{value}, '1000', 'JPY unit_amount has no decimals';

$pp->orders->checkout( %base, amount => '0.00', currency => 'EUR',
    items => [ { name => 'free', unit_amount => 0 } ] );
$pu = $sent{purchase_units}[0];
is $pu->{items}[0]{unit_amount}{value}, '0.00', 'zero-priced item is accepted';
is $pu->{amount}{breakdown}{item_total}{value}, '0.00', 'zero item_total';

eval { $pp->orders->checkout( %base, amount => 1, currency => 'EUR', items => [ { name => 'x' } ] ) };
like $@, qr/item unit_amount required/, 'missing unit_amount still croaks';

# The item total is added up in floating point: the noise of a long list must
# not be taken for extra decimals.
$pp->orders->checkout( %base, amount => '100.00', currency => 'EUR',
    items => [ map { { name => "x$_", unit_amount => '0.10' } } 1 .. 1000 ] );
$pu = $sent{purchase_units}[0];
is $pu->{amount}{breakdown}{item_total}{value}, '100.00', 'item total of 1000 items';

$pp->orders->checkout( %base, amount => 100.1 - 100, currency => 'EUR',
    items => [ { name => 'x', unit_amount => 0.1 + 0.2 - 0.2 } ] );
$pu = $sent{purchase_units}[0];
is $pu->{amount}{value}, '0.10', 'a computed amount is sent';
is $pu->{items}[0]{unit_amount}{value}, '0.10', 'a computed unit_amount is sent';

# Nothing is rounded away, and nothing is sent for a bad value.
%sent = ();
eval { $pp->orders->checkout( %base, amount => '0.25', currency => 'EUR',
    items => [ { name => 'x', unit_amount => '0.125', quantity => 2 } ] ) };
like $@, qr/more decimals than EUR has/, 'an item amount with three decimals croaks';

for my $qty ( 0, -1, 1.5, '1.0', '', 'two', '01', ' 1', "1\n", '1e3' ) {
    my $shown = $qty;
    $shown =~ s/\n/\\n/g;
    eval { $pp->orders->checkout( %base, amount => 1, currency => 'EUR',
        items => [ { name => 'x', unit_amount => 1, quantity => $qty } ] ) };
    like $@, qr/item quantity must be a positive integer/, "quantity '$shown' croaks";
}
is_deeply \%sent, {}, 'no request was made for any of them';

$pp->orders->checkout( %base, amount => 12, currency => 'EUR',
    items => [ { name => 'x', unit_amount => 1, quantity => '12' } ] );
is $sent{purchase_units}[0]{items}[0]{quantity}, '12', 'a two-digit quantity is sent';

$pp->orders->checkout( %base, amount => 1, currency => 'EUR',
    items => [ { name => 'x', unit_amount => 1, quantity => undef } ] );
is $sent{purchase_units}[0]{items}[0]{quantity}, '1', 'quantity defaults to 1';

done_testing;
