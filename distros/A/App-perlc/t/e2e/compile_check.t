#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 24;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
    skip_reason_for_making_symlinks
    temp_dir
);

# Each test builds its own small lib dir, so deliberately broken modules are never
# committed, where perltidy and perlcritic checks would reject them.

my %clean = (
    'Foo.pm'       => "package Foo;\nuse strict;\nuse warnings;\nuse Foo::Bar;\n1;\n",
    'Foo/Bar.pm'   => "package Foo::Bar;\nuse strict;\nuse warnings;\n1;\n",
    'Foo/Baz2.pm'  => "package Foo::Baz2;\nuse strict;\nuse warnings;\n1;\n",
    'Foo/Baz10.pm' => "package Foo::Baz10;\nuse strict;\nuse warnings;\n1;\n",
);

my $broken = "package Broken;\nuse strict;\nuse warnings;\nsub oops { \$undeclared = 1 }\n1;\n";

subtest 'clean lib directory passes' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%clean );
    my $result  = run_perlc( '--lib', $lib_dir );

    is( $result->{exit}, 0, 'exit 0' ) or diag $result->{stderr};
    like( $result->{stderr}, qr/syntax OK/, 'perl -c reports syntax OK' );
};

subtest 'strict error fails' => sub {
    plan 3;

    my $lib_dir = make_lib_dir( { %clean, 'Broken.pm' => $broken } );
    my $result  = run_perlc( '--lib', $lib_dir );

    isnt( $result->{exit}, 0, 'non-zero exit' );
    like( $result->{stderr}, qr/Global symbol "\$undeclared" requires explicit package name/, 'reports the error' );
    like( $result->{stderr}, qr/Broken\.pm/,                                                  'names the file' );
};

subtest '--ignore skips the broken package' => sub {
    plan 1;

    my $lib_dir = make_lib_dir( { %clean, 'Broken.pm' => $broken } );
    my $result  = run_perlc( '--lib', $lib_dir, '--ignore', 'Broken' );

    is( $result->{exit}, 0, 'exit 0' ) or diag $result->{stderr};
};

subtest '--ignore must match something' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%clean );
    my $result  = run_perlc( '--lib', $lib_dir, '--ignore', 'Nope::' );

    is( $result->{exit}, 2, 'usage exit' );
    is( $result->{stderr},
        "--ignore Nope:: does not match anything in $lib_dir\n\nRun perlc --help for usage.\n",
        'explains why, then where the usage is'
      );
};

subtest '--ignore rejects paths outside the lib directory' => sub {
    my @values = ( '../Foo.pm', '/etc/Foo.pm' );

    # Two assertions per value
    plan 2 * @values;

    my $lib_dir = make_lib_dir( \%clean );

    for my $value (@values) {
        my $result = run_perlc( '--lib', $lib_dir, '--ignore', $value );

        is( $result->{exit}, 2, "$value: usage exit" );
        is( $result->{stderr},
            "--ignore path must be relative to the lib directory: $value\n\nRun perlc --help for usage.\n",
            "$value: explains why, then where the usage is"
          );
    }
};

subtest '--isolated-namespace rejects a file' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%clean );
    my $result  = run_perlc( '--lib', $lib_dir, '--isolated-namespace', 'Foo.pm' );

    my $expected_message = '--isolated-namespace Foo.pm must be a namespace or directory, not a file';

    is( $result->{exit},   2,                                                    'usage exit' );
    is( $result->{stderr}, "$expected_message\n\nRun perlc --help for usage.\n", 'explains why, then where the usage is' );
};

subtest '--script-only builds the script without running it' => sub {
    plan 4;

    my $lib_dir = make_lib_dir( \%clean );
    my $result  = run_perlc( '--lib', $lib_dir, '--script-only', '--script-id', "e2e_$$" );

    is( $result->{exit}, 0, 'exit 0' ) or diag $result->{stderr};

    chomp( my $script_path = $result->{stdout} );
    my $script = path($script_path);

    ok( $script->is_file, 'prints the path of the script' );
    like( $script->basename, qr/\Aperlc_e2e_$$\.pl\z/, 'named by --script-id' );

    my @used = $script->slurp_utf8 =~ /^.* use (\S+) \(\);/mg;

    is( \@used, [qw(Foo Foo::Bar Foo::Baz2 Foo::Baz10)], 'every package, naturally sorted' );

    $script->remove;
};

subtest '--script-id must be one plain filename component' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%clean );
    my $result  = run_perlc( '--lib', $lib_dir, '--script-only', '--script-id', 'a/b' );

    my $expected_message = '--script-id a/b may only contain letters, numbers, underscores, dashes, and dots.';

    is( $result->{exit},   2,                                                    'usage exit' );
    is( $result->{stderr}, "$expected_message\n\nRun perlc --help for usage.\n", 'explains why, then where the usage is' );
};

subtest 'symlinked dirs are compile checked, stopping at a loop' => sub {
    if ( my $skip_reason = skip_reason_for_making_symlinks() ) {
        plan skip_all => $skip_reason;
    }

    plan 2;

    my $outside = temp_dir('outside');
    $outside->child('Bar.pm')->spew_utf8("package Linked::Bar;\nuse strict;\nuse warnings;\n1;\n");

    my $lib_dir = make_lib_dir( \%clean );
    symlink $outside, $lib_dir->child('Linked')      or die "Unable to link Linked: $!";
    symlink '..',     $lib_dir->child( 'Foo', 'Up' ) or die "Unable to link Foo/Up: $!";

    my $result = run_perlc( '--lib', $lib_dir, '--script-only' );

    is( $result->{exit}, 0, 'exit 0' ) or diag $result->{stderr};

    chomp( my $script_path = $result->{stdout} );
    my $script = path($script_path);

    my @used = $script->slurp_utf8 =~ /^.* use (\S+) \(\);/mg;

    is( \@used, [qw(Foo Foo::Bar Foo::Baz2 Foo::Baz10 Linked::Bar)], 'the linked package, once each' );

    $script->remove;
};

subtest '--isolated-namespace' => sub {
    plan 3;

    my %files = (
        'App.pm'       => "package App;\nuse strict;\nuse warnings;\n1;\n",
        'QA/Helper.pm' => "package QA::Helper;\nuse strict;\nuse warnings;\n1;\n",
    );

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, '--isolated-namespace', 'QA::' );

    is( $result->{exit}, 0, 'passes when nothing else uses it' ) or diag $result->{stderr};

    $lib_dir = make_lib_dir( { %files, 'App.pm' => "package App;\nuse strict;\nuse warnings;\nuse QA::Helper;\n1;\n" } );
    $result  = run_perlc( '--lib', $lib_dir, '--isolated-namespace', 'QA::' );

    isnt( $result->{exit}, 0, 'fails when used by other code' );

    my $expected_error
        = "--isolated-namespace QA:: was incorrectly loaded by other code.\n"
        . "Only code in QA:: may use it.  Loaded:\n"
        . "    QA::Helper\n"
        . "Rerun with --isolated-namespace-require to see the code that used it.\n";

    like( $result->{stderr}, qr/^\Q$expected_error\E/m, 'explains why' );
};

subtest '--fake-missing-cpan' => sub {
    plan 8;

    my $lib_dir
        = make_lib_dir( { 'NeedsCpan.pm' => "package NeedsCpan;\nuse strict;\nuse warnings;\nuse Not::Installed::Yet;\n1;\n" } );

    my $result = run_perlc( '--lib', $lib_dir );
    isnt( $result->{exit}, 0, 'fails without it' );
    like( $result->{stderr}, qr{Can't locate Not/Installed/Yet\.pm}, 'missing module' );

    $result = run_perlc( '--lib', $lib_dir, '--fake-missing-cpan', 'Not::Installed::Yet' );
    is( $result->{exit}, 0, 'passes with it' ) or diag $result->{stderr};
    like( $result->{stderr}, qr/Ignoring use of Not::Installed::Yet/, 'warns of the fake' );

    $result = run_perlc( '--lib', $lib_dir, '--fake-missing-cpan', 'Not::Installed::Yet', '--fake-missing-cpan-quiet' );
    is( $result->{exit}, 0, 'passes quietly' ) or diag $result->{stderr};
    unlike( $result->{stderr}, qr/Ignoring use/, 'without the warning' );

    $result = run_perlc( '--lib', $lib_dir, '--fake-missing-cpan', 'NeedsCpan::Thing' );
    isnt( $result->{exit}, 0, 'may not fake a package of the lib directory' );
    like( $result->{stderr}, qr/is within a namespace of the lib directory/, 'explains why' );
};

subtest '--env-override-json applies before any package is used' => sub {
    plan 4;

    my $lib_dir = make_lib_dir(
        {   'NeedsEnv.pm' => <<'END_OF_PM',
package NeedsEnv;
use strict;
use warnings;
BEGIN { die "PERLC_TEST_ENV is not set\n" if ( $ENV{PERLC_TEST_ENV} || '' ) ne 'on' }
1;
END_OF_PM
        }
    );

    local %ENV = %ENV;
    delete $ENV{PERLC_TEST_ENV};

    my $result = run_perlc( '--lib', $lib_dir );
    isnt( $result->{exit}, 0, 'fails without it' );

    $result = run_perlc( '--lib', $lib_dir, '--env-override-json', '{"PERLC_TEST_ENV":"on"}' );
    is( $result->{exit}, 0, 'passes with it' ) or diag $result->{stderr};

    $result = run_perlc( '--lib', $lib_dir, '--env-override-json', '["not","a","hash"]' );
    isnt( $result->{exit}, 0, 'rejects json that is not a hash' );
    like( $result->{stderr}, qr/must be a json hash/, 'explains why' );
};

subtest '--env-override-json options apply in order, null deleting a key' => sub {
    plan 1;

    my $lib_dir = make_lib_dir(
        {   'NeedsEnv.pm' => <<'END_OF_PM',
package NeedsEnv;
use strict;
use warnings;
BEGIN { die "PERLC_TEST_LATER is not 'second'\n" if ( $ENV{PERLC_TEST_LATER} || '' ) ne 'second' }
BEGIN { die "PERLC_TEST_KEPT is not 'kept'\n" if ( $ENV{PERLC_TEST_KEPT} || '' ) ne 'kept' }
BEGIN { die "PERLC_TEST_DELETED exists\n" if exists $ENV{PERLC_TEST_DELETED} }
1;
END_OF_PM
        }
    );

    local $ENV{PERLC_TEST_DELETED} = 'set';

    my $result = run_perlc(
        '--lib', $lib_dir,
        '--env-override-json' => '{"PERLC_TEST_LATER":"first","PERLC_TEST_KEPT":"kept","PERLC_TEST_DELETED":"first"}',
        '--env-override-json' => '{"PERLC_TEST_LATER":"second","PERLC_TEST_DELETED":null}',
    );
    is( $result->{exit}, 0, 'later options win, and null deletes' ) or diag $result->{stderr};
};

subtest '--env-override-json given again applies again, after those between' => sub {
    plan 1;

    my $lib_dir = make_lib_dir(
        {   'NeedsEnv.pm' => <<'END_OF_PM',
package NeedsEnv;
use strict;
use warnings;
BEGIN { die "PERLC_TEST_REPEATED is not 'first'\n" if ( $ENV{PERLC_TEST_REPEATED} || '' ) ne 'first' }
1;
END_OF_PM
        }
    );

    my $result = run_perlc(
        '--lib', $lib_dir,
        '--env-override-json' => '{"PERLC_TEST_REPEATED":"first"}',
        '--env-override-json' => '{"PERLC_TEST_REPEATED":"second"}',
        '--env-override-json' => '{"PERLC_TEST_REPEATED":"first"}',
    );
    is( $result->{exit}, 0, 'the repeat wins' ) or diag $result->{stderr};
};

subtest '--env-override-json with non-ASCII values' => sub {
    plan 2;

    my $lib_dir = make_lib_dir(
        {   'PrintsEnv.pm' => <<'END_OF_PM',
package PrintsEnv;
use strict;
use warnings;
BEGIN { print join( ' ', map { unpack 'H*', $_ } @ENV{qw(PERLC_TEST_ACCENT PERLC_TEST_EURO)} ), "\n" }
1;
END_OF_PM
        }
    );

    # JSON escapes, the same once decoded, as Windows may change other characters in arguments
    my $result
        = run_perlc( '--lib', $lib_dir, '--env-override-json' => '{"PERLC_TEST_ACCENT":"Zo\u00eb","PERLC_TEST_EURO":"\u20ac"}', );

    is( $result->{stdout}, "5a6fc3ab e282ac\n", 'sets them as UTF-8, as a shell does' );
    unlike( $result->{stderr}, qr/Wide character/, 'without a warning' );
};

subtest '--env-override-json with non-ASCII keys' => sub {
    plan 2;

    my $lib_dir = make_lib_dir(
        {   'PrintsEnv.pm' => <<'END_OF_PM',
package PrintsEnv;
use strict;
use warnings;
my @names;
BEGIN { @names = ( "PERLC_TEST_\xc3\x8b", "PERLC_TEST_\xe2\x82\xac", "PERLC_TEST_DELETED_\xc3\x8b" ) }
BEGIN { print join( ' ', map { exists $ENV{$_} ? $ENV{$_} : 'missing' } @names ), "\n" }
1;
END_OF_PM
        }
    );

    local $ENV{ 'PERLC_TEST_DELETED_' . pack 'H*', 'c38b' } = 'inherited';

    # JSON escapes, as for the values above.  Uppercase, as Windows makes every name.
    my $result = run_perlc( '--lib', $lib_dir,
        '--env-override-json' => '{"PERLC_TEST_\u00cb":"accent","PERLC_TEST_\u20ac":"euro","PERLC_TEST_DELETED_\u00cb":null}', );

    is( $result->{stdout}, "accent euro missing\n", 'sets and deletes the variables with UTF-8 names, as a shell does' );
    unlike( $result->{stderr}, qr/Wide character/, 'without a warning' );
};

subtest "the checked process loads none of perlc's dependencies" => sub {
    my @cases = (
        {   test_name => 'no options',
            options   => [],
        },
        {   test_name => 'every plugin with a runtime hook',
            options   => [
                '--verbose',
                '--warn-with-stack-trace',
                '--fake-missing-cpan'  => 'Not::Installed::Yet',
                '--env-override-json'  => '{"PERLC_TEST_ENV":"on"}',
                '--setup-do'           => 'setup.pl',
                '--setup-eval-cmd'     => qq{"$^X" print_setup.pl},
                '--isolated-namespace' => 'QA::',
            ],
        },
    );

    plan scalar @cases;

    # Any loaded by perlc would hide one a module forgot.  JSON::PP and
    # List::Util: --env-override-json decodes at build time.
    my $lib_dir = make_lib_dir(
        {   'NoPerlcDependencies.pm' => <<'END_OF_PM',
package NoPerlcDependencies;
use strict;
use warnings;
BEGIN { die "YAML::Tiny is loaded\n" if $INC{'YAML/Tiny.pm'} }
BEGIN { die "JSON::PP is loaded\n" if $INC{'JSON/PP.pm'} }
BEGIN { die "List::Util is loaded\n" if $INC{'List/Util.pm'} }
1;
END_OF_PM
            'QA/Helper.pm'   => "package QA::Helper;\nuse strict;\nuse warnings;\n1;\n",
            'setup.pl'       => qq{\$ENV{PERLC_TEST_ENV} = "on";\n},
            'print_setup.pl' => q{print q{$ENV{PERLC_TEST_ENV} = "on";};},
        }
    );

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $options   = $args->get_r('options');

        $args->done;

        my $result = run_perlc( '--lib', $lib_dir, @$options );

        is( $result->{exit}, 0, "$test_name: passes" ) or diag $result->{stderr};
    }
};

subtest 'a module using YAML::Tiny without loading it fails' => sub {
    plan 2;

    my $lib_dir = make_lib_dir(
        {   'ForgotYAMLTiny.pm' => <<'END_OF_PM',
package ForgotYAMLTiny;
use strict;
use warnings;
my $documents = YAML::Tiny::Load('');
1;
END_OF_PM
        }
    );

    my $result = run_perlc( '--lib', $lib_dir );

    isnt( $result->{exit}, 0, 'non-zero exit' );
    like( $result->{stderr}, qr/Undefined subroutine &YAML::Tiny::Load called/, 'as it would under plain perl' );
};

subtest 'unknown options are an error' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%clean );
    my $result  = run_perlc( '--lib', $lib_dir, '--no-such-option' );

    is( $result->{exit}, 2, 'usage exit' );
    is( $result->{stderr},
        "Unknown option: no-such-option\n\nRun perlc --help for usage.\n",
        'names it, then where the usage is'
      );
};

subtest '--lib must exist' => sub {
    plan 2;

    my $result = run_perlc( '--lib', '/no/such/perlc/lib' );

    isnt( $result->{exit}, 0, 'non-zero exit' );
    is( $result->{stderr},
        "The --lib /no/such/perlc/lib does not exist\n\nRun perlc --help for usage.\n",
        'explains why, then where the usage is'
      );
};

subtest '--plugin must load' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%clean );
    my $result  = run_perlc( '--lib', $lib_dir, '--plugin', 'No::Such::Plugin' );

    my $heading      = "Could not load --plugin No::Such::Plugin:\n";
    my $help_pointer = "\n\nRun perlc --help for usage.\n";

    isnt( $result->{exit}, 0, 'non-zero exit' );
    like(
        $result->{stderr},
        qr{\A\Q$heading\E    Can't locate No/Such/Plugin\.pm .*\Q$help_pointer\E\z}s,
        "with Perl's error, indented, then where the usage is"
    );
};

subtest "a plugin's usage error points to --help" => sub {
    plan 2;

    my $lib_dir = make_lib_dir(
        {   %clean,
            'Picky.pm' => <<'END_OF_PM',
package Picky;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub build_add_config {
    my ( $self, $config ) = @_;
    $self->throw_usage_error("Picky: $config is not allowed");
}
1;
END_OF_PM
        }
    );

    my $result = run_perlc( '--lib', $lib_dir, '--plugin', 'Picky=nope' );

    is( $result->{exit}, 2, 'exits as a usage error' );
    is( $result->{stderr},
        "Picky: nope is not allowed\n\nRun perlc --help for usage.\n",
        'with its message, then where the usage is'
      );
};

subtest '--lib needs no .perlcrc' => sub {
    plan 1;

    my $lib_dir = make_lib_dir( \%clean );
    $lib_dir->child('.perlcrc')->remove;

    my $result = run_perlc( '--lib', $lib_dir );

    is( $result->{exit}, 0, 'exit 0' ) or diag $result->{stderr};
};

# CPAN distribution leaves out lib/.perlcrc, else installed beside the modules,
# so this also checks it isn't needed
subtest 'compile checks its own lib' => sub {
    plan 1;

    my $result = run_perlc( '--lib', path($Bin)->parent(2)->child('lib') );

    is( $result->{exit}, 0, 'exit 0' ) or diag $result->{stderr};
};
