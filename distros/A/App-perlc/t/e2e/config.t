#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 8;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(make_lib_dir run_perlc temp_dir);

my $HEADER = App::perlc::Perlcrc->HEADER;

# Namespaces of %files, which perlc config add saves
my $NAMESPACES = "namespaces:\n  - Foo\n  - Legacy::Old\n  - Soap::Slow\n";

my %files = (
    'Foo.pm'        => "package Foo;\nuse strict;\nuse warnings;\n1;\n",
    'Legacy/Old.pm' => "package Legacy::Old;\nuse strict;\nuse warnings;\n1;\n",
    'Soap/Slow.pm'  => "package Soap::Slow;\nuse strict;\nuse warnings;\n1;\n",
);

subtest 'defaults' => sub {
    plan 12;

    my $lib_dir = make_lib_dir( \%files );

    my $result = run_perlc( qw(config add), '--lib', $lib_dir, '--ignore', 'Legacy::' );
    is( $result->{exit},   0,                     'perlc config add exits 0' ) or diag $result->{stderr};
    is( $result->{stdout}, "--ignore Legacy::\n", 'prints what was saved' );
    like( $lib_dir->child('.perlcrc')->slurp_utf8, qr/ignore:\n\s+- 'Legacy::'/, 'saved as yaml, one value per line' );

    $result = run_perlc( qw(config add), '--lib', $lib_dir, '--ignore', 'Legacy::', '--ignore', 'Soap::' );
    is( $result->{stdout}, "--ignore Legacy::\n--ignore Soap::\n", 'merges without repeating' );

    $result = run_perlc( qw(config list), '--lib', $lib_dir );
    is( $result->{exit},   0,                                      'perlc config list exits 0' );
    is( $result->{stdout}, "--ignore Legacy::\n--ignore Soap::\n", 'lists the defaults' );

    $result = run_perlc( qw(config delete), '--lib', $lib_dir, '--ignore', 'Soap::' );
    is( $result->{exit},   0,                     'perlc config delete exits 0' ) or diag $result->{stderr};
    is( $result->{stdout}, "--ignore Legacy::\n", 'only the given value is deleted' );

    $result = run_perlc( qw(config delete), '--lib', $lib_dir, '--ignore', 'Soap::' );
    is( $result->{exit}, 2, 'deleting a value that is not saved is a usage error' );
    is( $result->{stderr},
        "--ignore Soap:: is not saved\n\nRun perlc config --help for usage.\n",
        'explains why, then where the usage is'
      );

    $result = run_perlc( qw(config delete), '--lib', $lib_dir, '--ignore', 'Legacy::' );
    is( $result->{exit}, 0, 'deleting the last value exits 0' ) or diag $result->{stderr};
    is( $lib_dir->child('.perlcrc')->slurp_utf8,
        "$HEADER---\n$NAMESPACES", 'and leaves only the header and namespaces in the .perlcrc' );
};

subtest 'bare perlc config add creates the .perlcrc' => sub {
    plan 6;

    my $lib_dir = temp_dir('no_perlcrc');
    $lib_dir->child('Foo.pm')->spew_utf8( $files{'Foo.pm'} );

    my $result = run_perlc( qw(config add), '--lib', $lib_dir );
    is( $result->{exit},   0,  'exits 0 with nothing to save' ) or diag $result->{stderr};
    is( $result->{stdout}, '', 'prints the empty defaults' );
    ok( App::perlc::Perlcrc->new( dir => $lib_dir )->path->exists, 'the directory is now marked for perlc to find' );
    is( $lib_dir->child('.perlcrc')->slurp_utf8,
        "$HEADER---\nnamespaces:\n  - Foo\n",
        'with only the header and namespaces in the .perlcrc'
      );

    $result = run_perlc( qw(config list), '--lib', $lib_dir );
    is( $result->{exit},   0,  'the .perlcrc loads' ) or diag $result->{stderr};
    is( $result->{stdout}, '', 'with nothing saved' );
};

subtest 'unsavable options are rejected' => sub {
    plan 6;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( qw(config add), '--lib', $lib_dir, '--ignore', 'Foo', '--verbose' );

    is( $result->{exit}, 2, 'config add: usage exit' );
    is( $result->{stderr},
        "--verbose cannot be saved\n\nRun perlc config --help for usage.\n",
        'config add: explains why, then where the usage is'
      );

    $result = run_perlc( qw(config add no-soap), '--lib', $lib_dir, '--description', 'Skip Soap', '--ignore', 'Soap::' );
    is( $result->{exit}, 0, 'a custom option is saved' );

    $result = run_perlc( qw(config delete no-soap), '--lib', $lib_dir, '--verbose' );
    is( $result->{exit}, 2, 'config delete <name>: usage exit' );
    is( $result->{stderr},
        "--verbose cannot be saved\n\nRun perlc config --help for usage.\n",
        'config delete <name>: explains why, then where the usage is'
      );

    $result = run_perlc( qw(config list no-soap), '--lib', $lib_dir );
    is( $result->{stdout}, "--no-soap  # Skip Soap\n    --ignore Soap::\n", 'the custom option is kept' );
};

subtest 'invalid options are not saved' => sub {
    my @cases = (
        {   test_name => 'an --ignore matching nothing',
            args      => [qw(--ignore Nope::)],
        },
        {   test_name => 'a --script-id that is not one filename component',
            args      => [qw(--script-id a/b)],
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $test_name = delete $case->{test_name} // confess 'test_name is required';
        my $args      = delete $case->{args}      // confess 'args is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $lib_dir = make_lib_dir( \%files );
        my $result  = run_perlc( qw(config add), '--lib', $lib_dir, @$args );

        is( $result->{exit},                         2,  "$test_name: is a usage error" );
        is( $lib_dir->child('.perlcrc')->slurp_utf8, '', "$test_name: .perlcrc is unchanged" );
    }
};

subtest 'mistakes in a config subcommand are explained' => sub {
    my @cases = (
        {   test_name        => 'an unknown action',
            args             => [qw(config frob)],
            expected_message => 'Unknown config action: frob.  It may be add, delete or list.',
        },
        {   test_name        => 'deleting nothing',
            args             => [qw(config delete)],
            expected_message => 'perlc config delete needs a custom option name, or at least one of: '
                . '--env-override-json, --fake-missing-cpan, --ignore, --isolated-namespace, --isolated-namespace-require, '
                . '--lib-print, --plugin, --script-id, --setup-do, --setup-eval-cmd',
        },
        {   test_name        => 'the subcommand after an option',
            args             => [qw(--verbose config add)],
            expected_message => "The config subcommand comes first: perlc config ...",
            help_command     => 'perlc --help',
        },
    );

    plan 2 * @cases;

    my $lib_dir = make_lib_dir( \%files );

    for my $case (@cases) {
        my $test_name        = delete $case->{test_name}        // confess 'test_name is required';
        my $args             = delete $case->{args}             // confess 'args is required';
        my $expected_message = delete $case->{expected_message} // confess 'expected_message is required';
        my $help_command     = delete $case->{help_command}     // 'perlc config --help';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( @$args, '--lib', $lib_dir );

        is( $result->{exit}, 2, "$test_name: is a usage error" );
        is( $result->{stderr},
            "$expected_message\n\nRun $help_command for usage.\n",
            "$test_name: says why, then where the usage is"
          );
    }
};

subtest 'namespaces' => sub {
    plan 13;

    my $lib_dir = make_lib_dir( \%files );

    my $result = run_script_only($lib_dir);
    is( $result->{exit},   0, 'a .perlcrc without namespaces still loads' ) or diag $result->{stderr};
    is( $result->{stderr}, out_of_date( $lib_dir, 'it saves no namespaces' ), 'and is out of date, saying how to update it' );

    $result = run_perlc( qw(config list), '--lib', $lib_dir );
    is( $result->{stderr}, '', 'only when compile checking, not for a config action' );

    $result = run_perlc( qw(config add), '--lib', $lib_dir );
    is( $result->{exit},                         0,  'perlc config add exits 0' ) or diag $result->{stderr};
    is( $result->{stderr},                       '', 'without the warning, as it saves them' );
    is( $lib_dir->child('.perlcrc')->slurp_utf8, "$HEADER---\n$NAMESPACES", 'saves the namespaces observed' );

    $result = run_script_only($lib_dir);
    is( $result->{stderr}, '', 'no warning once they match' );

    $lib_dir->child( 'New', 'Thing.pm' )->touchpath->spew_utf8("package New::Thing;\n1;\n");
    $lib_dir->child('Legacy')->remove_tree;

    $result = run_script_only($lib_dir);
    is( $result->{stderr},
        out_of_date(
            $lib_dir,
            'it is for Foo, Legacy::Old and Soap::Slow, but the directory also holds New::Thing, and does not hold Legacy::Old'
        ),
        'a namespace added, and one removed'
      );

    $lib_dir->child( 'Foo', 'Bar.pm' )->touchpath->spew_utf8("package Foo::Bar;\n1;\n");

    my $stderr_before = $result->{stderr};
    $result = run_script_only($lib_dir);
    is( $result->{stderr}, $stderr_before, 'a module within a namespace saved changes nothing' );

    $result = run_perlc( qw(config add testdb), '--lib', $lib_dir, '--description', 'Point to the test db' );
    is( $result->{exit}, 0, 'perlc config add with a custom option exits 0' ) or diag $result->{stderr};
    like(
        $lib_dir->child('.perlcrc')->slurp_utf8,
        qr/^namespaces:\n  - Foo\n  - New::Thing\n  - Soap::Slow\n\z/m,
        'and replaces those saved with those observed too'
    );

    my $no_perlcrc = temp_dir('no_perlcrc');
    $no_perlcrc->child('Foo.pm')->spew_utf8( $files{'Foo.pm'} );

    $result = run_script_only($no_perlcrc);
    is( $result->{exit},   0,  'a lib directory without a .perlcrc' ) or diag $result->{stderr};
    is( $result->{stderr}, '', 'has nothing saved to be out of date' );
};

subtest 'invalid .perlcrc' => sub {
    plan 6;

    my $lib_dir = make_lib_dir( { %files, '.perlcrc' => "default_cli:\n  verbose: 1\n" } );

    my $result = run_perlc( '--lib', $lib_dir );
    isnt( $result->{exit}, 0, 'non-zero exit' );
    like( $result->{stderr}, qr/has default_cli verbose, which cannot be saved/, 'names the field' );

    $lib_dir->child('.perlcrc')->spew_utf8("surprise: {}\n");
    $result = run_perlc( '--lib', $lib_dir );
    like( $result->{stderr}, qr/has unknown fields: surprise/, 'unknown top level field' );

    $lib_dir->child('.perlcrc')->spew_utf8("dir: /tmp\n");
    $result = run_perlc( '--lib', $lib_dir );
    like( $result->{stderr}, qr/has unknown fields: dir/, 'dir, where it was loaded from, is not a saved field' );

    $lib_dir->child('.perlcrc')->spew_utf8("namespaces: Foo\n");
    $result = run_perlc( '--lib', $lib_dir );
    like( $result->{stderr}, qr/must have namespaces as a list of package names/, 'namespaces that are not a list' );

    $lib_dir->child('.perlcrc')->spew_utf8("namespaces:\n  - 'Foo::'\n");
    $result = run_perlc( '--lib', $lib_dir );
    like( $result->{stderr}, qr/must have namespaces as a list of package names/, 'a namespace that is not a package name' );
};

# A bug or an error reading it is not a usage error: dies with it, without the usage
subtest 'unreadable .perlcrc' => sub {
    my $lib_dir = make_lib_dir( { %files, '.perlcrc' => $NAMESPACES } );
    my $perlcrc = $lib_dir->child('.perlcrc');

    $perlcrc->chmod(0);
    skip_all 'this user can read a file without read permission, as root can' if -r $perlcrc;

    plan 3;

    my $result = run_perlc( '--lib', $lib_dir );
    isnt( $result->{exit}, 0, 'non-zero exit' );
    like( $result->{stderr}, qr/\Q$perlcrc\E.*: Permission denied/, 'the error reading it' );
    unlike( $result->{stderr}, qr/--help/, 'without pointing to --help' );
};

# Warning that $lib_dir's .perlcrc is out of date, as $reason
sub out_of_date {
    my ( $lib_dir, $reason ) = @_;

    return "The .perlcrc in $lib_dir is out of date, as $reason.\n" . "Run perlc config add --lib $lib_dir to update it.\n\n";
}

# run_perlc on $lib_dir, given @args, up to building the generated script, which
# is removed.  Result also has used: the packages the script uses
sub run_script_only {
    my ( $lib_dir, @args ) = @_;

    my $result = run_perlc( '--lib', $lib_dir, @args, '--script-only', '--script-id', "config_$$" );

    chomp( my $script_path = $result->{stdout} );

    if ( length $script_path ) {
        my $script = Path::Tiny::path($script_path);
        $result->{used} = [ $script->slurp_utf8 =~ /^.* use (\S+) \(\);/mg ];
        $script->remove;
    }

    return $result;
}
