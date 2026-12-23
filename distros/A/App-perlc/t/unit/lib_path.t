#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 3;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::LibPath;
use App::perlc::Path qw(path);

use Local::NamedArgs;

subtest 'lib_path and given_lib_path before set_lib_path' => sub {
    my @cases = (
        {   accessor         => 'lib_path',
            expected_message => 'App::perlc::LibPath lib_path is read before it is set',
        },
        {   accessor         => 'given_lib_path',
            expected_message => 'App::perlc::LibPath given_lib_path is read before it is set',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args             = Local::NamedArgs->new(%$case);
        my $accessor         = $args->get_r('accessor');
        my $expected_message = $args->get_r('expected_message');

        $args->done;

        my $error     = dies { App::perlc::LibPath->can($accessor)->() };
        my ($message) = split /\n/, $error || '';

        like( $message, qr/\A\Q$expected_message\E[ ]at[ ]/x, "$accessor: confesses" );
    }
};

subtest 'set_lib_path(given_lib_path => ?)' => sub {
    plan 3;

    App::perlc::LibPath::set_lib_path( given_lib_path => 'lib' );

    is( App::perlc::LibPath::given_lib_path(), 'lib',                            'given_lib_path is as given' );
    is( App::perlc::LibPath::lib_path(),       path('lib')->realpath->stringify, 'lib_path is its real path, as a string' );

    App::perlc::LibPath::set_lib_path( given_lib_path => undef );

    ok( dies { App::perlc::LibPath::lib_path() }, 'undef unsets it' );
};

subtest 'set_lib_path(given_lib_path => ?, lib_path => ?)' => sub {
    plan 2;

    App::perlc::LibPath::set_lib_path( given_lib_path => 'lib', lib_path => '/elsewhere/lib' );

    is( App::perlc::LibPath::given_lib_path(), 'lib',            'given_lib_path is as given' );
    is( App::perlc::LibPath::lib_path(),       '/elsewhere/lib', 'lib_path is as passed, not worked out' );
};
