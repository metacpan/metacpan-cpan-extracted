#!/usr/bin/env perl
use Test2::V0;
use Test2::Tools::Spec;
use Config;

BEGIN { $ENV{SHELL} = "/bin/bash" }

use FindBin;
use lib $FindBin::Bin;
use App::pperlbrew;
require "test2_helpers.pl";
use PPerlbrewTestHelpers qw(stdout_is);

mock_pperlbrew_install("perl-5.14.1");
mock_pperlbrew_lib_create('perl-5.14.1@nobita');

describe "env command," => sub {
    before_each 'cleanup env' => sub {
        delete $ENV{PERL_MB_OPT};
        delete $ENV{PERL_MM_OPT};
        delete $ENV{PERL_LOCAL_LIB_ROOT};
        delete $ENV{PPERLBREW_LIB};
        delete $ENV{PERL5LIB};
        delete $ENV{PPERLBREW_LIB_PREFIX};
    };

    describe "when invoked with a perl installation name,", sub {
        it "displays environment variables that should be set to use the given perl." => sub {
            my $app = App::pperlbrew->new("env", "perl-5.14.1");

            stdout_is {
                $app->run;
            } <<"OUT";
unset PERL5LIB
unset PERL_LOCAL_LIB_ROOT
unset PPERLBREW_LIB
export PPERLBREW_MANPATH="$App::pperlbrew::PPERLBREW_ROOT/perls/perl-5.14.1/man"
export PPERLBREW_PATH="$App::pperlbrew::PPERLBREW_ROOT/bin:$App::pperlbrew::PPERLBREW_ROOT/perls/perl-5.14.1/bin"
export PPERLBREW_PERL="perl-5.14.1"
export PPERLBREW_ROOT="$App::pperlbrew::PPERLBREW_ROOT"
export PPERLBREW_VERSION="$App::pperlbrew::VERSION"
OUT
        };
    };

    describe "when invoked with a perl installation name with lib name,", sub {
        it "displays local::lib-related environment variables that should be set to use the given perl." => sub {
            note 'pperlbrew env perl-5.14.1@nobita';

            my $PERL5LIB_maybe = $ENV{PERL5LIB} ? ":\$PERL5LIB" : "";
            my $app = App::pperlbrew->new("env", 'perl-5.14.1@nobita');

            my $lib_dir = "$App::pperlbrew::PPERLBREW_HOME/libs/perl-5.14.1\@nobita";
            stdout_is {
                $app->run;
            } <<"OUT";
export PERL5LIB="$lib_dir/lib/perl5${PERL5LIB_maybe}"
export PERL_LOCAL_LIB_ROOT="$lib_dir"
export PERL_MB_OPT="--install_base \\"$lib_dir\\""
export PERL_MM_OPT="INSTALL_BASE=$lib_dir"
export PPERLBREW_LIB="nobita"
export PPERLBREW_MANPATH="$lib_dir/man:$App::pperlbrew::PPERLBREW_ROOT/perls/perl-5.14.1/man"
export PPERLBREW_PATH="$lib_dir/bin:$App::pperlbrew::PPERLBREW_ROOT/bin:$App::pperlbrew::PPERLBREW_ROOT/perls/perl-5.14.1/bin"
export PPERLBREW_PERL="perl-5.14.1"
export PPERLBREW_ROOT="$App::pperlbrew::PPERLBREW_ROOT"
export PPERLBREW_VERSION="$App::pperlbrew::VERSION"
OUT
        }
    };

    describe "when invoked with a perl installation name with lib name and PPERLBREW_LIB_PREFIX set,", sub {
        it "displays PERL5LIB with PPERLBREW_LIB_PREFIX value first." => sub {
            note 'pperlbrew env perl-5.14.1@nobita';

            $ENV{PPERLBREW_LIB_PREFIX} = 'pperlbrew_lib_prefix';

            my $PERL5LIB_maybe = $ENV{PERL5LIB} ? ":\$PERL5LIB" : "";
            my $app = App::pperlbrew->new("env", 'perl-5.14.1@nobita');

            my $lib_dir = "$App::pperlbrew::PPERLBREW_HOME/libs/perl-5.14.1\@nobita";
            stdout_is {
                $app->run;
            } <<"OUT";
export PERL5LIB="$ENV{PPERLBREW_LIB_PREFIX}:$lib_dir/lib/perl5${PERL5LIB_maybe}"
export PERL_LOCAL_LIB_ROOT="$lib_dir"
export PERL_MB_OPT="--install_base \\"$lib_dir\\""
export PERL_MM_OPT="INSTALL_BASE=$lib_dir"
export PPERLBREW_LIB="nobita"
export PPERLBREW_MANPATH="$lib_dir/man:$App::pperlbrew::PPERLBREW_ROOT/perls/perl-5.14.1/man"
export PPERLBREW_PATH="$lib_dir/bin:$App::pperlbrew::PPERLBREW_ROOT/bin:$App::pperlbrew::PPERLBREW_ROOT/perls/perl-5.14.1/bin"
export PPERLBREW_PERL="perl-5.14.1"
export PPERLBREW_ROOT="$App::pperlbrew::PPERLBREW_ROOT"
export PPERLBREW_VERSION="$App::pperlbrew::VERSION"
OUT
        }
    }
};

done_testing;
