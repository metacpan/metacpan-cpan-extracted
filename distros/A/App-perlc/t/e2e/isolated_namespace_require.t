#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 7;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

# Source of package $pkg, with each of @lines, such as a use, after the pragmas
sub module_source {
    my ( $pkg, @lines ) = @_;

    my $module_source = join "\n", "package $pkg;", 'use strict;', 'use warnings;', @lines, "1;\n";

    return $module_source;
}

subtest 'a require of an isolated namespace by code outside it fails, at the require' => sub {
    my @cases = (
        {   test_name => 'outside code using an isolated namespace',
            files     => {
                'App.pm'       => module_source( 'App', 'use QA::Helper;' ),
                'QA/Helper.pm' => module_source('QA::Helper'),
            },
            isolated       => ['QA'],
            expected_error => "--isolated-namespace QA:: was used by other code, while checking App.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
            expected_using_file => 'App.pm',
        },
        {   test_name => 'use parent of an isolated package',
            files     => {
                'App.pm'       => module_source( 'App', "use parent 'QA::Helper';" ),
                'QA/Helper.pm' => module_source('QA::Helper'),
            },
            isolated       => ['QA'],
            expected_error => "--isolated-namespace QA:: was used by other code, while checking App.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
            expected_using_file => 'App.pm',
        },
        {   test_name => 'use base of an isolated package',
            files     => {
                'App.pm'       => module_source( 'App', "use base 'QA::Helper';" ),
                'QA/Helper.pm' => module_source('QA::Helper'),
            },
            isolated       => ['QA'],
            expected_error => "--isolated-namespace QA:: was used by other code, while checking App.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
            expected_using_file => 'App.pm',
        },
        {   test_name => 'an isolated namespace using one checked after it',
            files     => {
                'Alpha/Uses.pm' => module_source( 'Alpha::Uses', 'use Beta::Used;' ),
                'Beta/Used.pm'  => module_source('Beta::Used'),
            },
            isolated       => [ 'Alpha', 'Beta' ],
            expected_error => "--isolated-namespace Beta:: was used by other code, while checking Alpha::Uses.\n"
                . 'Only code in Beta:: may use it.  Required Beta::Used',
            expected_using_file => 'Alpha/Uses.pm',
        },

        # Alpha::Used already loaded when Beta::Uses uses it
        {   test_name => 'an isolated namespace using one checked before it',
            files     => {
                'Alpha/Used.pm' => module_source('Alpha::Used'),
                'Beta/Uses.pm'  => module_source( 'Beta::Uses', 'use Alpha::Used;' ),
            },
            isolated       => [ 'Alpha', 'Beta' ],
            expected_error => "--isolated-namespace Alpha:: was used by other code, while checking Beta::Uses.\n"
                . 'Only code in Alpha:: may use it.  Required Alpha::Used',
            expected_using_file => 'Beta/Uses.pm',
        },
        {   test_name => 'a --setup-do file requiring an isolated package',
            files     => {
                'App.pm'       => module_source('App'),
                'QA/Helper.pm' => module_source('QA::Helper'),
                'setup.pl'     => "require QA::Helper;\n1;\n",
            },
            isolated       => ['QA'],
            options        => [ '--setup-do' => 'setup.pl' ],
            expected_error => "--setup-do setup.pl failed: "
                . "--isolated-namespace QA:: was used by other code, before any package was checked.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
            expected_using_file => 'setup.pl',
        },
    );

    plan 3 * @cases;

    for my $case (@cases) {
        my $args                = Local::NamedArgs->new(%$case);
        my $test_name           = $args->get_r('test_name');
        my $files               = $args->get_r('files');
        my $isolated            = $args->get_r('isolated');
        my $options             = $args->get_o( 'options', [] );
        my $expected_error      = $args->get_r('expected_error');
        my $expected_using_file = $args->get_r('expected_using_file');

        $args->done;

        my $lib_dir = make_lib_dir($files);

        my $result = run_perlc(
            '--lib', $lib_dir,
            ( map { ( '--isolated-namespace' => $_ ) } @$isolated ),
            '--isolated-namespace-require', @$options,
        );

        isnt( $result->{exit}, 0, "$test_name: fails" );
        like(
            $result->{stderr},
            qr/^\Q$expected_error\E at /m,
            "$test_name: names the namespace, the package checked and the package required"
        );
        # Either, as Perl 5.44 gives a --setup-do file no frame of its own
        like(
            $result->{stderr},
            qr{(?:^\Q$expected_error\E| called) at \S*\Q$expected_using_file\E line \d+}m,
            "$test_name: reported at, or with a stack trace through, the file using it"
        );
    }
};

subtest 'a require of an isolated namespace whose error is caught still fails' => sub {
    my @cases = (
        {   test_name => 'by the package being checked',
            files     => {
                'App.pm'       => module_source( 'App', 'BEGIN { eval { require QA::Helper; 1 } }' ),
                'QA/Helper.pm' => module_source('QA::Helper'),
            },
            expected_error => "--isolated-namespace QA:: was used by other code, while checking App.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
            expected_using_file => 'App.pm',
        },
        {   test_name => 'by the package being checked, twice',
            files     => {
                'App.pm' =>
                    module_source( 'App', 'BEGIN { eval { require QA::Helper; 1 } }', 'BEGIN { eval { require QA::Other; 1 } }' ),
                'QA/Helper.pm' => module_source('QA::Helper'),
                'QA/Other.pm'  => module_source('QA::Other'),
            },
            expected_error => "--isolated-namespace QA:: was used by other code, while checking App.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
            expected_using_file => 'App.pm',
        },
        {   test_name => 'by a --setup-do file',
            files     => {
                'App.pm'       => module_source('App'),
                'QA/Helper.pm' => module_source('QA::Helper'),
                'setup.pl'     => "eval { require QA::Helper; 1 };\n1;\n",
            },
            options        => [ '--setup-do' => 'setup.pl' ],
            expected_error => "--isolated-namespace QA:: was used by other code, before any package was checked.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
            expected_using_file => 'setup.pl',
        },
    );

    plan 3 * @cases;

    for my $case (@cases) {
        my $args                = Local::NamedArgs->new(%$case);
        my $test_name           = $args->get_r('test_name');
        my $files               = $args->get_r('files');
        my $options             = $args->get_o( 'options', [] );
        my $expected_error      = $args->get_r('expected_error');
        my $expected_using_file = $args->get_r('expected_using_file');

        $args->done;

        my $lib_dir = make_lib_dir($files);

        my $result = run_perlc(
            '--lib', $lib_dir,
            '--isolated-namespace' => 'QA::',
            '--isolated-namespace-require', @$options,
        );

        isnt( $result->{exit}, 0, "$test_name: fails" );
        like( $result->{stderr}, qr/^\Q$expected_error\E at /m, "$test_name: with the first error caught" );
        like(
            $result->{stderr},
            qr{(?:^\Q$expected_error\E| called) at \S*\Q$expected_using_file\E line \d+}m,
            "$test_name: reported at, or with a stack trace through, the file using it"
        );
    }
};

subtest 'code in an isolated namespace may use it' => sub {
    plan 1;

    my $lib_dir = make_lib_dir(
        {   'App.pm'           => module_source('App'),
            'QA/Helper.pm'     => module_source( 'QA::Helper', 'use QA::Fixture;', "use parent 'QA::Base';" ),
            'QA/Base.pm'       => module_source('QA::Base'),
            'QA/Fixture.pm'    => module_source('QA::Fixture'),
            'QA/Inner/Uses.pm' => module_source( 'QA::Inner::Uses', 'use QA::Helper;' ),
        }
    );

    my $result = run_perlc( '--lib', $lib_dir, '--isolated-namespace', 'QA::', '--isolated-namespace-require' );

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};
};

# A bare require, of the file named in $_
subtest 'a bare require is checked like any other' => sub {
    skip_all 'a bare require may crash perl before 5.16 while require is overridden (perl #78260)' if $] < 5.016;

    my @cases = (
        {   test_name      => 'of a package outside the isolated namespace',
            required_file  => 'App/Used.pm',
            expected_error => undef,
        },
        {   test_name      => 'of an isolated package',
            required_file  => 'QA/Helper.pm',
            expected_error => "--isolated-namespace QA:: was used by other code, while checking App.\n"
                . 'Only code in QA:: may use it.  Required QA::Helper',
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args           = Local::NamedArgs->new(%$case);
        my $test_name      = $args->get_r('test_name');
        my $required_file  = $args->get_r('required_file');
        my $expected_error = $args->get_o('expected_error');

        $args->done;

        my $lib_dir = make_lib_dir(
            {   'App.pm'       => module_source( 'App', "BEGIN { local \$_ = '$required_file'; require; }" ),
                'App/Used.pm'  => module_source('App::Used'),
                'QA/Helper.pm' => module_source('QA::Helper'),
            }
        );

        my $result = run_perlc( '--lib', $lib_dir, '--isolated-namespace', 'QA::', '--isolated-namespace-require' );

        is( $result->{exit} ? 0 : 1, defined $expected_error ? 0 : 1, "$test_name: fails only when isolated" )
            or diag $result->{stderr};

        if ( defined $expected_error ) {
            like( $result->{stderr}, qr/^\Q$expected_error\E at /m, "$test_name: names the package required" );
        } else {
            unlike( $result->{stderr}, qr/^Use of uninitialized value/m, "$test_name: no warning of a missing file name" );
        }
    }
};

subtest 'require is overridden only with --isolated-namespace-require' => sub {
    my @cases = (
        {   test_name           => 'without it',
            options             => [],
            expected_overridden => 0,
        },
        {   test_name           => 'with it',
            options             => ['--isolated-namespace-require'],
            expected_overridden => 1,
        },
    );

    plan 2 * @cases;

    my $lib_dir = make_lib_dir(
        {   'NotOverridden.pm' => module_source(
                'NotOverridden', q{BEGIN { die "CORE::GLOBAL::require is overridden\n" if defined &CORE::GLOBAL::require }}
            ),
            'QA/Helper.pm' => module_source('QA::Helper'),
        }
    );

    for my $case (@cases) {
        my $args                = Local::NamedArgs->new(%$case);
        my $test_name           = $args->get_r('test_name');
        my $options             = $args->get_r('options');
        my $expected_overridden = $args->get_r('expected_overridden');

        $args->done;

        my $result = run_perlc( '--lib', $lib_dir, '--isolated-namespace', 'QA::', @$options );

        is( $result->{exit} ? 0 : 1, $expected_overridden ? 0 : 1, "$test_name: passes only when not overridden" )
            or diag $result->{stderr};
        is( $result->{stderr} =~ /^CORE::GLOBAL::require is overridden\n/m ? 1 : 0,
            $expected_overridden, "$test_name: overridden only with it" );
    }
};

subtest 'saved in the .perlcrc, and switched off on the command line' => sub {
    plan 9;

    my $lib_dir = make_lib_dir(
        {   'NotOverridden.pm' => module_source(
                'NotOverridden', q{BEGIN { die "CORE::GLOBAL::require is overridden\n" if defined &CORE::GLOBAL::require }}
            ),
            'QA/Helper.pm' => module_source('QA::Helper'),
        }
    );

    my $result = run_perlc( qw(config add), '--lib', $lib_dir, '--isolated-namespace', 'QA::', '--isolated-namespace-require' );
    is( $result->{exit},   0,                                                           'perlc config add exits 0' );
    is( $result->{stdout}, "--isolated-namespace QA::\n--isolated-namespace-require\n", 'prints it saved, as a flag' );

    $result = run_perlc( '--lib', $lib_dir );
    isnt( $result->{exit}, 0, 'the saved one overrides require' );
    like( $result->{stderr}, qr/^CORE::GLOBAL::require is overridden\n/m, 'as the module sees' );

    $result = run_perlc( '--lib', $lib_dir, '--no-isolated-namespace-require' );
    is( $result->{exit}, 0, '--no-isolated-namespace-require switches it off' ) or diag $result->{stderr};

    $result = run_perlc( qw(config delete), '--lib', $lib_dir, '--no-isolated-namespace-require' );
    like( $result->{stderr}, qr/^--no-isolated-namespace-require is not saved\n/m, 'deleting the opposite is not saved' );

    $result = run_perlc( qw(config delete), '--lib', $lib_dir, '--isolated-namespace-require' );
    is( $result->{exit},   0,                             'perlc config delete exits 0' );
    is( $result->{stdout}, "--isolated-namespace QA::\n", 'leaving the rest saved' );

    $result = run_perlc( '--lib', $lib_dir );
    is( $result->{exit}, 0, 'and require is no longer overridden' ) or diag $result->{stderr};
};

subtest 'an isolated package loaded before require is overridden' => sub {
    plan 2;

    my $lib_dir = make_lib_dir(
        {   'App.pm'       => module_source('App'),
            'QA/Helper.pm' => module_source('QA::Helper'),
        }
    );

    # Loaded into every perl, before perlc overrides require
    local $ENV{PERL5OPT} = "-I$lib_dir -MQA::Helper";

    my $result = run_perlc( '--lib', $lib_dir, '--isolated-namespace', 'QA::', '--isolated-namespace-require' );

    isnt( $result->{exit}, 0, 'fails' );

    my $expected_error
        = "--isolated-namespace QA:: was incorrectly loaded by other code.\n"
        . "Only code in QA:: may use it.  Loaded:\n"
        . "    QA::Helper\n";

    like( $result->{stderr}, qr/^\Q$expected_error\E(?!Rerun)/m, 'lists what was loaded, not suggesting the option in use' );
};
