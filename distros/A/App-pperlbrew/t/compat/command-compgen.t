#!/usr/bin/env perl
use Test2::V0;
use Test2::Tools::Spec;

use FindBin;
use lib $FindBin::Bin;
use App::pperlbrew;
require "test2_helpers.pl";
use PPerlbrewTestHelpers qw( stdout_from );

$ENV{PPERLBREW_DEBUG_COMPLETION} = 0;

my @perls = qw(
    perl-5.12.3
    perl-5.12.4
    perl-5.14.1
    perl-5.14.2
);
mock_pperlbrew_install($_) for @perls;

{
    no warnings 'redefine';
    sub App::pperlbrew::current_perl { "perl-5.12.3" }
}

describe "compgen command," => sub {
    describe "when there is no args", sub {
        it "displays a list of subcommands", sub {
            my $app = App::pperlbrew->new("compgen");

            my $out = stdout_from { $app->run; };

            my @subcommands = sort split ' ', $out;
            is join(' ', @subcommands), join(' ', sort $app->commands());
        };
    };
    describe "when there is a part of a subcommand", sub {
        it "displays a list of l*", sub {
            my $part = "l";
            my $app = App::pperlbrew->new("compgen", 1, 'pperlbrew',  $part);

            my $out = stdout_from { $app->run; };

            my @subcommands = sort split ' ', $out;
            is join(' ', @subcommands),
               join(' ', sort grep { /\A \Q$part\E /xms } $app->commands());
        };
        it "'versio[tab]' is completed as 'version'", sub {
            my $part = "versio";
            my $app = App::pperlbrew->new("compgen", 1, 'pperlbrew',  $part);

            my $out = stdout_from { $app->run; };

            my @subcommands = sort split ' ', $out;
            is join(' ', @subcommands),
               join(' ', 'version');
        };
    };
    foreach my $use(qw(use switch)) {
        describe "given '$use' subcommand", sub {
            it "'use [tab]' suggests a list of installed perls", sub {
                my $app = App::pperlbrew->new(
                    "compgen", 2, 'pperlbrew', 'use');

                my $out = stdout_from { $app->run; };

                my @subcommands = sort split ' ', $out;
                is join(' ', @subcommands),
                   join(' ', sort @perls);
            };
            it "'use 5.12 [tab]' suggests perls with /5\\.12/", sub {
                my $app = App::pperlbrew->new(
                    "compgen", 2, 'pperlbrew', 'use', '5.12');

                my $out = stdout_from { $app->run; };

                my @subcommands = sort split ' ', $out;
                is join(' ', @subcommands),
                   join(' ', sort( qw(perl-5.12.3 perl-5.12.4) ));
            };
        };
    }
};

done_testing;
