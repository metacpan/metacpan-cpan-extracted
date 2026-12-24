#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use Scalar::Util qw(blessed);

# Plan tests for both implementations
plan tests => 2;

subtest 'Pure-Perl (PP) Tests' => sub {
    plan tests => 9;

    # Require PP module dynamically
    use_ok('Store::Indexed::PP');

    # Instance 1: Managing user profile data
    my $user_store = Store::Indexed::PP->new(qw(username email status));
    isa_ok($user_store, 'Store::Indexed::PP');

    # Instance 2: Managing inventory product data (different fields entirely)
    my ($prod_store, $prod_pkg) = Store::Indexed::PP->new(qw(sku price stock));
    isa_ok($prod_store, 'Store::Indexed::PP');

    # Test set/get capability on Instance 1 (Users)
    my $id_alice = 0;
    ok($user_store->can("set_username"), 'User store responds to set_username');
    $user_store->set_username($id_alice, 'alice');
    $user_store->set_email($id_alice, 'alice@example.com');

    # Test set/get capability on Instance 2 (Products)
    my $id_item = 42;
    ok($prod_store->can("set_sku"), 'Product store responds to set_sku');
    $prod_store->set_sku($id_item, 'SKU-9988');
    $prod_store->set_price($id_item, '19.95');

    # Verify cross-contamination does NOT happen at the method/data level
    is($user_store->get_username($id_alice), 'alice', 'User store successfully retrieved username');
    is($prod_store->get_sku($id_item), 'SKU-9988', 'Product store successfully retrieved SKU');

    ok(!$user_store->can("get_sku"), 'User store cannot invoke product-specific methods');
    ok(!$prod_store->can("get_username"), 'Product store cannot invoke user-specific methods');
};

subtest 'XS Tests' => sub {
    plan tests => 12;

    # Require XS module dynamically
    use_ok('Store::Indexed::XS');

    # Instance 1: Managing user profile data
    my $user_store = Store::Indexed::XS->new(qw(username email status));
    isa_ok($user_store, 'Store::Indexed::XS');
    
    my $user_pkg = blessed($user_store);
    like($user_pkg, qr/^Store::Indexed::XS::I::[\w\:]+$/, 'XS User package is dynamically unique');

    # Instance 2: Managing inventory product data
    my $prod_store = Store::Indexed::XS->new(qw(sku price stock));
    isa_ok($prod_store, 'Store::Indexed::XS');
    
    my $prod_pkg = blessed($prod_store);
    like($prod_pkg, qr/^Store::Indexed::XS::I::[\w\:]+$/, 'XS Product package is dynamically unique');
    isnt($user_pkg, $prod_pkg, 'Both XS instances live in distinct packages');

    # Test standard behaviors on Instance 1 (Users)
    my $id_bob = 1;
    ok($user_store->can("set_username"), 'XS User store responds to set_username');
    $user_store->set_username($id_bob, 'bob');
    $user_store->set_email($id_bob, 'bob@example.com');

    # Test standard behaviors on Instance 2 (Products)
    my $id_gadget = 10;
    ok($prod_store->can("set_sku"), 'XS Product store responds to set_sku');
    $prod_store->set_sku($id_gadget, 'SKU-1122');
    $prod_store->set_price($id_gadget, '149.99');

    # Verify retrieval stability
    is($user_store->get_username($id_bob), 'bob', 'XS User store successfully retrieved username');
    is($prod_store->get_sku($id_gadget), 'SKU-1122', 'XS Product store successfully retrieved SKU');

    # Enforce API namespace isolation boundaries
    ok(!$user_store->can("get_sku"), 'XS User store cannot access product-specific methods');
    ok(!$prod_store->can("get_username"), 'XS Product store cannot access user-specific methods');
};
