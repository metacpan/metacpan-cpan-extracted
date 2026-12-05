#!/usr/bin/env perl
use Test2::V0;
use Test2::Plugin::IOEvents;
use Test2::Tools::Spec;

BEGIN {
    delete $ENV{PPERLBREW_HOME};
    delete $ENV{PPERLBREW_ROOT};
    delete $ENV{PPERLBREW_LIB};
}

use FindBin;
use lib $FindBin::Bin;

use App::pperlbrew;
require "test2_helpers.pl";

use File::Spec::Functions qw( catdir );

mock_pperlbrew_install("perl-5.12.3");
mock_pperlbrew_install("perl-5.12.4");
mock_pperlbrew_install("perl-5.14.1");
mock_pperlbrew_install("perl-5.14.2");

{
    no warnings 'redefine';
    sub App::pperlbrew::current_perl { "perl-5.12.3" }
}

describe "list command," => sub {
    describe "when there no libs under PPERLBREW_HOME,", sub {
        it "displays a list of perl installation names", sub {
            my $app = App::pperlbrew->new("list");
            my $events = intercept { $app->run() };
            like $events,
                [
                    {info => [{tag => 'STDOUT', details => qr/^(\s|\*)\sc?perl-?\d\.\d{1,3}[_.]\d{1,2}\s+/}]}
                ],
                'Cannot find Perl in output';
        };
    };

    describe "when there are lib under PPERLBREW_HOME,", sub {
        before_each setup_dirs => sub {
            unless ( -d catdir($App::pperlbrew::PPERLBREW_HOME, "libs", 'perl-5.12.3@nobita') ) {
                App::pperlbrew->new("lib", "create", "nobita")->run;
            }
            unless ( -d catdir($App::pperlbrew::PPERLBREW_HOME, "libs", 'perl-5.12.3@shizuka') ) {
                App::pperlbrew->new("lib", "create", "shizuka")->run;
            }
        };

        it "displays lib names" => sub {
            my $app = App::pperlbrew->new("list");
            my $events = intercept { $app->run() };
            like $events,
                [
                    {info => [{tag => 'STDOUT', details => qr/^(\s|\*)\sc?perl-?\d\.\d{1,3}[_.]\d{1,2}(@\w+)?/}]}
                ],
                'Cannot find Perl with libraries in output';
        };

        it "marks currently activated lib", sub {
            $ENV{PPERLBREW_LIB} = "nobita";
            my $app = App::pperlbrew->new("list");
            my $events = intercept { $app->run() };
            like $events,
                [
                    {info => [{tag => 'STDOUT', details => qr/^(\s|\*)\sc?perl-?\d\.\d{1,3}[_.]\d{1,2}(\@nobita)?/}]}
                ],
                'Cannot find Perl with libraries in output';
        };
        describe "when `--no-decoration` is given", sub {
            it "does not mark anything", sub {
                $ENV{PPERLBREW_LIB} = "nobita";
                my $app;
                my $events = intercept {
                    $app = App::pperlbrew->new("list", "--no-decoration");
                    $app->run();
                };
                like $events,
                    [
                        {info => [{tag => 'STDOUT', details => qr/^perl-?\d\.\d{1,3}[_.]\d{1,2}(@\w+)?/}]}
                    ],
                    'No decoration mark in the output';
                };
        };
    };

    it "lists undecorated names without an active library", sub {
        my $app = App::pperlbrew->new("list", "--no-decoration");
        my $events = intercept { $app->run() };
        like $events,
            [
                {info => [{tag => 'STDOUT', details => qr/^perl-?\d\.\d{1,3}[_.]\d{1,2}(@\w+)?/}]}
            ],
            'No decoration mark in the output';
    };
};

done_testing;
