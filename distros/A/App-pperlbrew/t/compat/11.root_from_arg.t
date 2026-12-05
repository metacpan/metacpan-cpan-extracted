#!/usr/bin/env perl
use Test2::V0;
use Test2::Tools::Spec;
use Test2::Tools::ClassicCompare qw/is_deeply/;
use Data::Dumper;

use FindBin;
use lib $FindBin::Bin;
use App::pperlbrew;
require "test2_helpers.pl";

use File::Temp qw(tempdir);

sub looks_like_pperlbrew_root;

# We will override these in the tests below
local $App::pperlbrew::PPERLBREW_ROOT;
local $ENV{PPERLBREW_ROOT};
local $ENV{HOME};

describe "App::pperlbrew#root method" => sub {
    before_each init => sub {
        $App::pperlbrew::PPERLBREW_ROOT = '/pperlbrew/root';
        $ENV{PPERLBREW_ROOT} = '/env/root';
        $ENV{HOME} = '/home';
    };

    it "should return \$App::pperlbrew::PPERLBREW_ROOT if provided" => sub {
        my $app = App::pperlbrew->new;

        looks_like_pperlbrew_root $app->root, '/pperlbrew/root';
    };

    it "should default to \$ENV{PPERLBREW_ROOT} if provided" => sub {
        local $App::pperlbrew::PPERLBREW_ROOT;

        my $app = App::pperlbrew->new;

        looks_like_pperlbrew_root $app->root, '/env/root';
    };

    it "should default to \$ENV{HOME} subpath" => sub {
        local $App::pperlbrew::PPERLBREW_ROOT;
        local $ENV{PPERLBREW_ROOT};

        my $app = App::pperlbrew->new;

        looks_like_pperlbrew_root $app->root, '/home/perl5/pperlbrew';
    };

    it "should return the instance property of 'root' if set" => sub {
        my $app = App::pperlbrew->new;
        $app->root("/fnord");

        looks_like_pperlbrew_root $app->root, "/fnord";
    };
};

describe "App::pperlbrew->new" => sub {
    it "should accept --root args and treat it as the value of PPERLBREW_ROOT for the instance" => sub {
        my $temp_pperlbrew_root = tempdir( CLEANUP => 1);

        my $app = App::pperlbrew->new("--root" => $temp_pperlbrew_root);

        looks_like_pperlbrew_root $app->root, $temp_pperlbrew_root;
    };
};

done_testing;

sub looks_like_pperlbrew_root {
    my ($got, $expected) = @_;

    is_deeply($got, $expected,
        'Return value comparison failed') or return;

    is_deeply("$got", "$App::pperlbrew::PPERLBREW_ROOT",
        "Global \$PPERLBREW_ROOT comparison failed") or return;

    isa_ok($got, 'App::PPerlbrew::Path::Root');
}
