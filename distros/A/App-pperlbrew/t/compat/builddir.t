#!/usr/bin/env perl
use Test2::V0;
use Test2::Tools::Spec;

use FindBin;
use lib $FindBin::Bin;
use App::pperlbrew;
require "test2_helpers.pl";

sub looks_like_pperlbrew_builddir;

describe "App::pperlbrew#builddir method" => sub {
    it "should return path in \$App::pperlbrew::PPERLBREW_ROOT normally" => sub {
        local $App::pperlbrew::PPERLBREW_ROOT = '/pperlbrew/root';
        my $app = App::pperlbrew->new;

        looks_like_pperlbrew_builddir $app->builddir, '/pperlbrew/root/build';
    };

    it "should return path relative to root" => sub {
        my $app = App::pperlbrew->new;
        $app->root("/fnord");

        looks_like_pperlbrew_builddir $app->builddir, "/fnord/build";
    };
};

describe "App::pperlbrew->new" => sub {
    it "should accept --builddir args" => sub {
        local $App::pperlbrew::PPERLBREW_ROOT = '/pperlbrew/root';
        my $app = App::pperlbrew->new("--builddir" => "/pperlbrew/buildroot");

        looks_like_pperlbrew_builddir $app->builddir, "/pperlbrew/buildroot";
    };
};

done_testing;

sub looks_like_pperlbrew_builddir {
    my ($got, $expected) = @_;
    is "$got", "$expected", "builddir is $expected";
    isa_ok $got, 'App::PPerlbrew::Path';
}
