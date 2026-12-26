#!/usr/bin/env perl

use strict;
use warnings;

use Test::Tester tests => 10;

use Capture::Tiny qw(capture);
use Config;
use FindBin qw($Bin);
use Test::More;

use App::perlc::Path qw(path);
use Test::perlc;

use lib "$Bin/../lib";
use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    temp_dir
);

# Most cases run a stub perlc, which records its arguments and prints and exits
# as the case gives; the last subtests run the real perlc

my $BIN_PERLC = path( $Bin, '..', '..', 'bin', 'perlc' )->realpath;

subtest 'perlc_ok([invalid args])' => sub {
    my $empty_dir = temp_dir('empty');

    my @cases = (
        {   test_name        => 'an unrecognized argument',
            args             => [ perlc => stub_perlc(), lib => 'lib' ],
            path             => $ENV{PATH},
            expected_message => qr{\A \QUnrecognized parameters: lib \E}x,
        },
        {   test_name        => 'a perlc that does not exist',
            args             => [ perlc => "$empty_dir/perlc" ],
            path             => $ENV{PATH},
            expected_message => qr{\A \QNo perlc script at $empty_dir/perlc \E}x,
        },
        {   test_name        => 'no perlc on PATH',
            args             => [],
            path             => "$empty_dir",
            expected_message => qr{\A \QNo perlc script found on PATH; give its path as perlc => '/path/to/perlc' \E}x,
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $named_args       = Local::NamedArgs->new(%$case);
        my $test_name        = $named_args->get_r('test_name');
        my $args             = $named_args->get_r('args');
        my $path             = $named_args->get_r('path');
        my $expected_message = $named_args->get_r('expected_message');

        $named_args->done;

        local $ENV{PATH} = $path;

        local $@ = '';
        my $lived = eval {
            run_tests( sub { perlc_ok(@$args) } );
            1;
        };
        my ($message) = split /\n/, $@;

        ok( !$lived, "$test_name: dies" );
        like( $message, $expected_message, "$test_name: says why" );
    }
};

subtest 'perlc_ok(perlc => ?)' => sub {
    my $on_path = stub_perlc( stdout => "/on/path/lib\n" );
    my $given   = stub_perlc( stdout => "/given/lib\n" );

    my @cases = (
        {   test_name     => 'not given: the first on PATH',
            args          => [],
            path          => join( $Config{path_sep}, temp_dir('empty'), $on_path->parent, $given->parent ),
            expected_name => 'perlc_ok /on/path/lib',
        },
        {   test_name     => 'given: that one, wherever PATH has one',
            args          => [ perlc => "$given" ],
            path          => $on_path->parent->stringify,
            expected_name => 'perlc_ok /given/lib',
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $named_args    = Local::NamedArgs->new(%$case);
        my $test_name     = $named_args->get_r('test_name');
        my $args          = $named_args->get_r('args');
        my $path          = $named_args->get_r('path');
        my $expected_name = $named_args->get_r('expected_name');

        $named_args->done;

        local $ENV{PATH} = $path;

        my ( undef, $result ) = run_tests( sub { perlc_ok(@$args) } );

        is( $result->{name}, $expected_name, "$test_name: runs it" );
    }
};

subtest 'perlc_ok(options => ?)' => sub {
    my @cases = (
        {   test_name     => 'not given',
            args          => [],
            expected_argv => ['--lib-print'],
        },
        {   test_name     => 'given',
            args          => [ options => [ '--plugin', 'Some::Plugin=1' ] ],
            expected_argv => [ '--lib-print', '--plugin', 'Some::Plugin=1' ],
        },
        {   test_name     => 'given, with --lib',
            args          => [ options => [ '--lib', 'some/lib', '--verbose' ] ],
            expected_argv => [ '--lib-print', '--lib', 'some/lib', '--verbose' ],
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $named_args    = Local::NamedArgs->new(%$case);
        my $test_name     = $named_args->get_r('test_name');
        my $args          = $named_args->get_r('args');
        my $expected_argv = $named_args->get_r('expected_argv');

        $named_args->done;

        my $stub = stub_perlc();

        run_tests( sub { perlc_ok( perlc => "$stub", @$args ) } );

        is_deeply( [ recorded_argv($stub) ], $expected_argv, "$test_name: passes --lib-print, then them" );
    }
};

subtest 'perlc_ok(name => ?)' => sub {
    my @cases = (
        {   test_name     => 'given',
            args          => [ name => 'compiles' ],
            stdout        => "/some/lib\n",
            exit          => 0,
            expected_name => 'compiles',
        },
        {   test_name     => 'not given: with the lib directory perlc printed first',
            args          => [],
            stdout        => "/some/lib\nSortShuffle seed 1.\n",
            exit          => 0,
            expected_name => 'perlc_ok /some/lib',
        },
        {   test_name     => 'not given, with Windows line endings',
            args          => [],
            stdout        => "/some/lib\r\n",
            exit          => 0,
            expected_name => 'perlc_ok /some/lib',
        },
        {   test_name     => 'not given, and perlc failed before printing the lib directory',
            args          => [],
            stdout        => '',
            exit          => 2,
            expected_name => 'perlc_ok',
        },
    );

    plan tests => scalar @cases;

    for my $case (@cases) {
        my $named_args    = Local::NamedArgs->new(%$case);
        my $test_name     = $named_args->get_r('test_name');
        my $args          = $named_args->get_r('args');
        my $stdout        = $named_args->get_r('stdout');
        my $exit          = $named_args->get_r('exit');
        my $expected_name = $named_args->get_r('expected_name');

        $named_args->done;

        my $stub = stub_perlc( stdout => $stdout, exit => $exit );

        my ( undef, $result ) = run_tests( sub { perlc_ok( perlc => "$stub", @$args ) } );

        is( $result->{name}, $expected_name, $test_name );
    }
};

subtest 'perlc_ok(allow_warnings => ?): what perlc printed and how it exited' => sub {
    my @cases = (
        {   test_name            => 'exit 0 with only the syntax OK line',
            stdout               => "/some/lib\n",
            stderr               => "perlc_x.pl syntax OK\n",
            expected_diag        => undef,
            expected_strict_diag => undef,
        },
        {   test_name            => 'exit 0 with only the syntax OK line, with Windows line endings',
            stdout               => "/some/lib\r\n",
            stderr               => "perlc_x.pl syntax OK\r\n",
            expected_diag        => undef,
            expected_strict_diag => undef,
        },
        {   test_name            => 'exit 0 with a warning',
            stdout               => "/some/lib\n",
            stderr               => "Useless use of a constant at Foo.pm line 3.\nperlc_x.pl syntax OK\n",
            expected_diag        => undef,
            expected_strict_diag => "  perlc wrote to STDERR more than the syntax OK line\n"
                . "  STDOUT:\n"
                . "    /some/lib\n"
                . "  STDERR:\n"
                . "    Useless use of a constant at Foo.pm line 3.\n"
                . "    perlc_x.pl syntax OK\n",
        },
        {   test_name            => 'exit 0 with the syntax OK line not last',
            stdout               => "/some/lib\n",
            stderr               => "perlc_x.pl syntax OK\nA notice.\n",
            expected_diag        => undef,
            expected_strict_diag => "  perlc wrote to STDERR more than the syntax OK line\n"
                . "  STDOUT:\n"
                . "    /some/lib\n"
                . "  STDERR:\n"
                . "    perlc_x.pl syntax OK\n"
                . "    A notice.\n",
        },
        {   test_name     => 'exit 2, with nothing on STDOUT',
            stdout        => '',
            stderr        => "Unknown option: nope\n",
            exit          => 2,
            expected_diag => "  perlc exited 2\n"                #
                . "  STDERR:\n"
                . "    Unknown option: nope\n",
        },
        {   test_name     => 'a failed check, with output not ending in a newline',
            stdout        => "/some/lib\nFoo",
            stderr        => 'Died at Foo.pm line 3.',
            exit          => 255,
            expected_diag => "  perlc exited 255\n"
                . "  STDOUT:\n"
                . "    /some/lib\n"
                . "    Foo\n"
                . "  STDERR:\n"
                . "    Died at Foo.pm line 3.\n",
        },
    );

    if ( $Config{osname} ne 'MSWin32' ) {
        push @cases, {
            test_name     => 'killed by a signal',
            stdout        => "/some/lib\n",
            stderr        => '',
            signal        => 9,
            expected_diag => "  perlc died with signal 9\n"    #
                . "  STDOUT:\n" . "    /some/lib\n",
        };
    }

    plan tests => 4 * @cases;

    for my $case (@cases) {
        my $args          = Local::NamedArgs->new(%$case);
        my $test_name     = $args->get_r('test_name');
        my $stdout        = $args->get_r('stdout');
        my $stderr        = $args->get_r('stderr');
        my $exit          = $args->get_o( 'exit',   0 );
        my $signal        = $args->get_o( 'signal', 0 );
        my $expected_diag = $args->get_o('expected_diag');

        # A failure with warnings allowed fails the strict check the same way
        my $expected_strict_diag = $args->get_o( 'expected_strict_diag', $expected_diag );

        $args->done;

        my $stub = stub_perlc( stdout => $stdout, stderr => $stderr, exit => $exit, signal => $signal );

        my @checks = (
            {   check_name    => 'strict',
                args          => [],
                expected_diag => $expected_strict_diag,
            },
            {   check_name    => 'allow_warnings',
                args          => [ allow_warnings => 1 ],
                expected_diag => $expected_diag,
            },
        );

        for my $check (@checks) {
            my $check_name          = $check->{check_name};
            my $check_args          = $check->{args};
            my $check_expected_diag = $check->{expected_diag};

            my $returned;
            my ( undef, $result ) = run_tests( sub { $returned = perlc_ok( perlc => "$stub", @$check_args ) } );

            is( $returned ? 1 : 0, defined $check_expected_diag ? 0 : 1, "$check_name, $test_name: passes only with no diag" );
            is( $result->{diag}, $check_expected_diag || '', "$check_name, $test_name: shows perlc's output only on a failure" );
        }
    }
};

subtest 'perlc_ok: a failure is reported at the line that called it' => sub {
    plan tests => 2;

    my $stub = stub_perlc( exit => 255 );

    my ( undef, $strict_result ) = run_tests( sub { perlc_ok( perlc => "$stub" ) } );
    is( $strict_result->{depth}, 1, 'strict' );

    my ( undef, $allow_warnings_result ) = run_tests( sub { perlc_ok( perlc => "$stub", allow_warnings => 1 ) } );
    is( $allow_warnings_result->{depth}, 1, 'allow_warnings' );
};

subtest 'perlc_ok: the real perlc' => sub {
    my @cases = (
        {   test_name                  => 'packages that compile cleanly',
            files                      => { 'Clean.pm' => "package Clean;\n1;\n" },
            expected_allow_warnings_ok => 1,
            expected_strict_ok         => 1,
        },
        {   test_name                  => 'a package with a warning',
            files                      => { 'Warns.pm' => "package Warns;\nmy \$x;\nmy \$x;\n1;\n" },
            expected_allow_warnings_ok => 1,
            expected_strict_ok         => 0,
        },
        {   test_name                  => 'a package that does not compile',
            files                      => { 'Broken.pm' => "package Broken;\nuse strict;\n\$x = 1;\n1;\n" },
            expected_allow_warnings_ok => 0,
            expected_strict_ok         => 0,
        },
        {   test_name                  => 'shuffled with a seed SortShuffle picks, which it prints to STDOUT',
            files                      => { 'Clean.pm' => "package Clean;\n1;\n" },
            options                    => [ '--plugin', 'App::perlc::Plugin::SortShuffle' ],
            expected_allow_warnings_ok => 1,
            expected_strict_ok         => 1,
        },
    );

    plan tests => 3 * @cases;

    for my $case (@cases) {
        my $args                       = Local::NamedArgs->new(%$case);
        my $test_name                  = $args->get_r('test_name');
        my $files                      = $args->get_r('files');
        my $options                    = $args->get_o( 'options', [] );
        my $expected_strict_ok         = $args->get_r('expected_strict_ok');
        my $expected_allow_warnings_ok = $args->get_r('expected_allow_warnings_ok');

        $args->done;

        # Namespaces saved, so perlc writes no notice to STDERR
        my @namespaces = sort keys %$files;

        for (@namespaces) {
            s/\.pm\z//;
        }

        my $saved_namespaces = join '', map {"  - $_\n"} @namespaces;

        my $lib_dir = make_lib_dir( { '.perlcrc' => "---\nnamespaces:\n$saved_namespaces", %$files } );

        my @args = ( perlc => "$BIN_PERLC", options => [ '--lib', "$lib_dir", @$options ] );

        my ( undef, $strict_result )         = run_tests( sub { perlc_ok(@args) } );
        my ( undef, $allow_warnings_result ) = run_tests( sub { perlc_ok( @args, allow_warnings => 1 ) } );

        is( $strict_result->{name},       "perlc_ok $lib_dir",         "$test_name: named for the lib directory" );
        is( $strict_result->{ok},         $expected_strict_ok,         "$test_name: strict" );
        is( $allow_warnings_result->{ok}, $expected_allow_warnings_ok, "$test_name: allow_warnings" );
    }
};

subtest 'perlc_ok: the real perlc on an empty lib directory' => sub {
    plan tests => 1;

    my $lib_dir = temp_dir('empty_lib');

    my ( undef, $result ) = run_tests( sub { perlc_ok( perlc => "$BIN_PERLC", options => [ '--lib', "$lib_dir" ] ) } );

    ok( !$result->{ok}, 'fails' );
};

subtest 'perlc_ok: the SYNOPSIS on this repository' => sub {
    plan tests => 1;

    my $repository_lib = path( $Bin, '..', '..', 'lib' )->stringify;

    my ( undef, $result )
        = run_tests( sub { perlc_ok( perlc => "$BIN_PERLC", options => [ '--lib', $repository_lib ] ) } );

    ok( $result->{ok}, 'perlc_ok passes on perlc itself' ) or diag $result->{diag};
};

subtest 'perlc_ok: a plugin installed beside Test::perlc, found with use lib' => sub {
    plan tests => 2;

    my $root     = temp_dir('installed_root')->realpath;
    my $checkout = path( $Bin, '..', '..' )->realpath;
    my $lib_dir  = make_lib_dir( { '.perlcrc' => "---\nnamespaces:\n  - Clean\n", 'Clean.pm' => "package Clean;\n1;\n" } );

    for my $file ( $checkout->child('MANIFEST')->lines_utf8( { chomp => 1 } ) ) {
        next if $file !~ m{\Alib/.+[.]pm\z};

        $checkout->child($file)->copy( $root->child($file)->touchpath );
    }

    # Away from ../lib, so this perlc uses the App::perlc in @INC
    my $perlc = $root->child('script/bin/perlc')->touchpath;
    $checkout->child('bin/perlc')->copy($perlc);

    $root->child('lib/Third/Plug.pm')->touchpath->spew_utf8(<<'END_OF_PM');
package Third::Plug;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_setup { return }
1;
END_OF_PM

    my $test_script = $root->child('perlc.t');
    $test_script->spew_utf8(<<"END_OF_TEST");
use strict;
use warnings;
use lib '@{[ $root->child('lib') ]}';
use Test::More tests => 1;
use Test::perlc;
perlc_ok( perlc => '$perlc', options => [ '--lib', '$lib_dir', '--plugin', 'Third::Plug' ] );
END_OF_TEST

    my ( $stdout, $stderr, $status ) = capture { system $^X, "$test_script"; $? };

    is( $status, 0, 'passes' ) or diag $stdout, $stderr;
    is( $stderr, '', 'nothing on STDERR' );
};

# Stub perlc in a new temp_dir: records its arguments, one per line, then prints
# stdout and stderr, and exits with exit, or is killed by signal
sub stub_perlc {    ## no critic (RequireArgUnpacking) unpacked by Local::NamedArgs
    my $args = Local::NamedArgs->new(@_);

    my $stdout = $args->get_o( 'stdout', '' );
    my $stderr = $args->get_o( 'stderr', '' );
    my $exit   = $args->get_o( 'exit',   0 );
    my $signal = $args->get_o( 'signal', 0 );

    $args->done;

    my $stub_dir = temp_dir('stub');

    $stub_dir->child('stdout')->spew_raw($stdout);
    $stub_dir->child('stderr')->spew_raw($stderr);

    my $stub = $stub_dir->child('perlc');

    $stub->spew_raw(<<"END_STUB");
use strict;
use warnings;

use File::Basename qw(dirname);

\$| = 1;    # STDOUT written before any signal

my \$dir = dirname(__FILE__);

open my \$argv_fh, '>:raw', "\$dir/argv" or die "\$dir/argv: \$!";
print {\$argv_fh} map { "\$_\\n" } \@ARGV;
close \$argv_fh;

for my \$stream ( [ stdout => \\*STDOUT ], [ stderr => \\*STDERR ] ) {
    open my \$fh, '<', "\$dir/\$stream->[0]" or die "\$dir/\$stream->[0]: \$!";
    print { \$stream->[1] } do { local \$/; <\$fh> };
}

kill $signal, \$\$ if $signal;

exit $exit;
END_STUB

    return $stub;
}

# Arguments the stub perlc ran with
sub recorded_argv {
    my ($stub) = @_;

    my @recorded_argv = $stub->parent->child('argv')->lines_raw( { chomp => 1 } );

    return @recorded_argv;
}
