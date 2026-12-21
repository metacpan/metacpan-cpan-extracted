#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 2;

use Carp qw(confess);
use Config qw(%Config);
use Cwd ();
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Util qw(cmd_output);

use Local::PerlcTest qw(temp_dir);

subtest 'cmd_output([invalid args])' => sub {
    my @cases = (
        {   test_name        => 'an unrecognized parameter',
            args             => [ cmd => 'true', working_dir => '.', directory => '.' ],
            expected_message => 'Unrecognized parameters: directory',
        },
        {   test_name        => 'no cmd',
            args             => [ working_dir => '.' ],
            expected_message => 'cmd is required',
        },
        {   test_name        => 'no working_dir',
            args             => [ cmd => 'true' ],
            expected_message => 'working_dir is required',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $test_name        = delete $case->{test_name}        // confess 'test_name is required';
        my $args             = delete $case->{args}             // confess 'args is required';
        my $expected_message = delete $case->{expected_message} // confess 'expected_message is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $error     = dies { cmd_output(@$args) };
        my ($message) = split /\n/, $error // '';

        like( $message, qr/\A\Q$expected_message\E[ ]at[ ]/x, "$test_name: confesses" );
    }
};

subtest 'cmd_output(cmd => ?, working_dir => ?)' => sub {
    my $cmd_dir     = temp_dir('cmd_dir');
    my $missing_dir = $cmd_dir->child('missing');

    $cmd_dir->child('marker.pl')->spew(qq{print "in the working_dir\\n";\n});

    my @cases = (
        {   test_name       => 'a command',
            cmd             => 'echo printed',
            working_dir     => $cmd_dir,
            expected_output => "printed\n",
        },
        {   test_name       => 'a relative path, from the working_dir',
            cmd             => qq{"$^X" marker.pl},
            working_dir     => $cmd_dir,
            expected_output => "in the working_dir\n",
        },
        {   test_name      => 'a working_dir that does not exist',
            cmd            => 'echo printed',
            working_dir    => $missing_dir,
            expected_error => "unable to chdir to $missing_dir: No such file or directory\n",
        },
        {   test_name      => 'a non-zero exit',
            cmd            => 'exit 3',
            working_dir    => $cmd_dir,
            expected_error => "exit 3 exited with status 3\n",
        },
    );

    if ( $Config{osname} ne 'MSWin32' ) {

        # perl, not the shell: OpenBSD's sh exits 128 + 15 on TERM (#474)
        my $signal_cmd = qq{exec "$^X" -e 'kill TERM => \$\$'};

        push @cases,
            {
            test_name      => 'a signal',
            cmd            => $signal_cmd,
            working_dir    => $cmd_dir,
            expected_error => "$signal_cmd died with signal 15\n",
            };
    }

    plan 2 * @cases;

    my $cwd = Cwd::getcwd();

    for my $case (@cases) {
        my $test_name       = delete $case->{test_name}   // confess 'test_name is required';
        my $cmd             = delete $case->{cmd}         // confess 'cmd is required';
        my $working_dir     = delete $case->{working_dir} // confess 'working_dir is required';
        my $expected_output = delete $case->{expected_output};
        my $expected_error  = delete $case->{expected_error};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $output;
        my $error = dies { $output = cmd_output( cmd => $cmd, working_dir => $working_dir ) };

        is( [ $output, $error ], [ $expected_output, $expected_error ], "$test_name: output, or dies with why" );
        is( Cwd::getcwd(),       $cwd,                                  "$test_name: back in the cwd" );
    }
};
