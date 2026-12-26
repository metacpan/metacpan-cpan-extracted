#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 1;

use Config qw(%Config);
use File::Spec ();
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Util qw(running_perl);

use Local::NamedArgs;
use Local::PerlcTest qw(temp_dir);

# The working directory of each case:
#
#     bin/perl      a file to find, never run
#     empty/
subtest 'running_perl() is a full path' => sub {
    my $working_dir = temp_dir('working_dir');
    my $bin_dir     = $working_dir->child('bin');
    my $empty_dir   = $working_dir->child('empty');

    $bin_dir->child('perl')->touchpath;
    $empty_dir->mkdir;

    my $perl_in_bin   = File::Spec->catfile( "$bin_dir", 'perl' );
    my $relative_perl = File::Spec->catfile( 'bin',      'perl' );

    my @cases = (
        {   test_name     => 'an absolute path, as it is',
            executable    => $perl_in_bin,
            path_dirs     => ["$empty_dir"],
            expected_perl => $perl_in_bin,
        },
        {   test_name     => 'a relative path, from the current directory',
            executable    => $relative_perl,
            path_dirs     => ["$empty_dir"],
            expected_perl => $perl_in_bin,
        },
        {   test_name     => 'a bare name, from the first directory on PATH that has it',
            executable    => 'perl',
            path_dirs     => [ "$empty_dir", "$bin_dir" ],
            expected_perl => $perl_in_bin,
        },
        {   test_name     => 'a bare name, from a relative directory on PATH',
            executable    => 'perl',
            path_dirs     => ['bin'],
            expected_perl => $perl_in_bin,
        },
    );

    plan scalar @cases;

    my $cwd = File::Spec->rel2abs( File::Spec->curdir );
    chdir $working_dir or die "chdir $working_dir: $!";

    for my $case (@cases) {
        my $named_args    = Local::NamedArgs->new(%$case);
        my $test_name     = $named_args->get_r('test_name');
        my $executable    = $named_args->get_r('executable');
        my $path_dirs     = $named_args->get_r('path_dirs');
        my $expected_perl = $named_args->get_r('expected_perl');

        $named_args->done;

        my $running_perl = do {
            local $^X        = $executable;    # as if started so
            local $ENV{PATH} = join $Config{path_sep}, @$path_dirs;

            running_perl();
        };

        is( $running_perl, $expected_perl, $test_name );
    }

    chdir $cwd or die "chdir $cwd: $!";
};
