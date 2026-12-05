#!/usr/bin/env perl
use Test2::V0;
use FindBin;
use lib $FindBin::Bin;
use App::pperlbrew;
require "test2_helpers.pl";

sub looks_like_pperlbrew_home;

local $App::pperlbrew::PPERLBREW_HOME = '/pperlbrew/home';
local $ENV{PPERLBREW_HOME} = '/env/home';
local $ENV{HOME} = '/home';

subtest "App::pperlbrew#home method" => sub {
    subtest "it should return \$App::pperlbrew::PPERLBREW_HOME if provided" => sub {
        my $app = App::pperlbrew->new;

        looks_like_pperlbrew_home $app->home, '/pperlbrew/home';
    };

    subtest "it should default to \$ENV{PPERLBREW_HOME} if provided" => sub {
        local $App::pperlbrew::PPERLBREW_HOME;

        my $app = App::pperlbrew->new;

        looks_like_pperlbrew_home $app->home, '/env/home';
    };

    subtest "it should default to \$ENV{HOME} subpath" => sub {
        local $App::pperlbrew::PPERLBREW_HOME;
        local $ENV{PPERLBREW_HOME};

        my $app = App::pperlbrew->new;

        looks_like_pperlbrew_home $app->home, '/home/.pperlbrew';
    };

    subtest "it should return the instance property of 'home' if set" => sub {
        my $app = App::pperlbrew->new;
        $app->home("/fnord");

        looks_like_pperlbrew_home $app->home, "/fnord";
    };
};

done_testing;

sub looks_like_pperlbrew_home {
    my ($got, $expected) = @_;

    isa_ok $got, 'App::PPerlbrew::Path';
    is "$got", "$expected";
    is "$got", "$App::pperlbrew::PPERLBREW_HOME";
}
