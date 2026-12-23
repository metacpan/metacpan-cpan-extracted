#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 1;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Util qw(perl_literal);

use Local::NamedArgs;

subtest perl_literal => sub {
    my @cases = (
        {   test_name => 'plain string',
            value     => 'Foo::Bar',
            expected  => q{"Foo::Bar"},
        },
        {   test_name => 'control characters and sigils are escaped',
            value     => "a\tb\n\$x \@y",
            expected  => q{"a\tb\n\$x \@y"},
        },
        {   test_name => 'a byte past ASCII is escaped',
            value     => 'caf' . chr 0xE9,
            expected  => q{"caf\351"},
        },
        {   test_name => 'a wide character is escaped',
            value     => chr 0x263A,
            expected  => q{"\x{263a}"},
        },
        {   test_name => 'undef',
            value     => undef,
            expected  => 'undef',
        },
        {   test_name => 'nested data on one line, keys sorted',
            value     => [ { b => 2, a => [ 1, 'x' ] } ],
            expected  => q{[{a => [1,"x"],b => 2}]},
        },
        {   test_name => 'a blessed hash',
            value     => bless( { config => ['Foo::Bar'] }, 'My::Plugin' ),
            expected  => q{bless( {config => ["Foo::Bar"]}, 'My::Plugin' )},
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $value     = $args->get_r('value');
        my $expected  = $args->get_r('expected');

        $args->done;

        my $literal         = perl_literal($value);
        my $evaluated_value = eval $literal;          ## no critic (ProhibitStringyEval)
        confess "Unable to eval $literal: $@" if $@;

        is( $literal,         $expected, "$test_name: literal" );
        is( $evaluated_value, $value,    "$test_name: evaluates back to the value" );
    }
};
