#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 7;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

my $HEADER = App::perlc::Perlcrc->HEADER;

# Namespaces of %files, which perlc config add saves
my $NAMESPACES = "namespaces:\n  - Foo\n  - Legacy::Old\n  - Soap::Slow\n";

my %files = (
    'Foo.pm'        => "package Foo;\nuse strict;\nuse warnings;\n1;\n",
    'Legacy/Old.pm' => "package Legacy::Old;\nuse strict;\nuse warnings;\n1;\n",
    'Soap/Slow.pm'  => "package Soap::Slow;\nuse strict;\nuse warnings;\n1;\n",
);

subtest 'custom options' => sub {
    plan 8;

    my $lib_dir = make_lib_dir( \%files );

    my $result = run_perlc( qw(config add no-soap), '--lib', $lib_dir, '--ignore', 'Soap::' );
    is( $result->{exit}, 2, 'a new custom option requires a description' );
    is( $result->{stderr},
        "--no-soap is neither a perlc option nor a saved custom option.  To add it, give a --description.\n\nRun perlc config --help for usage.\n",
        'explains why, then where the usage is'
      );

    $result
        = run_perlc( qw(config add no-soap), '--lib', $lib_dir, '--description', 'Skip the Soap modules', '--ignore', 'Soap::' );
    is( $result->{exit}, 0, 'saved with a description' ) or diag $result->{stderr};

    $result = run_perlc( qw(config list), '--lib', $lib_dir );
    is( $result->{stdout}, "--no-soap  # Skip the Soap modules\n    --ignore Soap::\n", 'listed with its options indented' );

    $result = run_perlc( '--lib', $lib_dir, '--no-soap', '--script-only', '--script-id', "config_$$" );
    is( $result->{exit}, 0, 'the custom option is accepted' ) or diag $result->{stderr};

    chomp( my $script_path = $result->{stdout} );
    my $script = path($script_path);
    my @used   = $script->slurp_utf8 =~ /^.* use (\S+) \(\);/mg;
    is( \@used, [qw(Foo Legacy::Old)], 'and applies its --ignore' );
    $script->remove;

    $result = run_perlc( '--lib', $lib_dir, '--no-soa', '--script-only', '--script-id', "config_$$" );
    is( $result->{exit}, 0, 'the custom option may be abbreviated' ) or diag $result->{stderr};

    chomp( $script_path = $result->{stdout} );
    $script = path($script_path);
    @used   = $script->slurp_utf8 =~ /^.* use (\S+) \(\);/mg;
    is( \@used, [qw(Foo Legacy::Old)], 'and still applies its --ignore' );
    $script->remove;
};

subtest 'a custom option with only a description' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( qw(config add testdb), '--lib', $lib_dir, '--description', 'Point to the test db' );
    is( $result->{exit}, 0, 'saved without any options' ) or diag $result->{stderr};
    is( $lib_dir->child('.perlcrc')->slurp_utf8,
        $HEADER . "---\ncustom_options:\n  -\n    description: 'Point to the test db'\n    name: testdb\n" . $NAMESPACES,
        'saves no empty defaults'
      );
};

subtest 'custom options are saved sorted by name' => sub {
    plan 1;

    my $lib_dir = make_lib_dir( \%files );
    run_perlc( qw(config add zeta),  '--lib', $lib_dir, '--description', 'Last' );
    run_perlc( qw(config add alpha), '--lib', $lib_dir, '--description', 'First' );

    my @saved_names = $lib_dir->child('.perlcrc')->slurp_utf8 =~ /^    name: (\S+)\n/mg;
    is( \@saved_names, [qw(alpha zeta)], 'whatever order they were added in' );
};

subtest 'a custom option named after the action' => sub {
    plan 8;

    my $lib_dir = make_lib_dir( \%files );

    run_perlc( qw(config add no-soap), '--lib', $lib_dir, '--description', 'Skip the Soap modules', '--ignore', 'Soap::' );
    run_perlc( qw(config add no-soap), '--lib', $lib_dir, '--ignore',      'Legacy::' );
    run_perlc( qw(config add testdb),  '--lib', $lib_dir, '--description', 'Point to the test db' );

    my $result = run_perlc( qw(config list no-soap), '--lib', $lib_dir );
    is( $result->{exit}, 0, 'perlc config list <name> exits 0' ) or diag $result->{stderr};
    is( $result->{stdout},
        "--no-soap  # Skip the Soap modules\n    --ignore Soap::\n    --ignore Legacy::\n",
        'lists only that custom option'
      );

    $result = run_perlc( qw(config delete no-soap), '--lib', $lib_dir, '--ignore', 'Legacy::' );
    is( $result->{exit},   0, 'perlc config delete <name> with options exits 0' ) or diag $result->{stderr};
    is( $result->{stdout}, "--no-soap  # Skip the Soap modules\n    --ignore Soap::\n", 'deletes only the given value' );

    $result = run_perlc( qw(config delete no-soap), '--lib', $lib_dir );
    is( $result->{exit},   0, 'perlc config delete <name> alone exits 0' ) or diag $result->{stderr};
    is( $result->{stdout}, "--testdb  # Point to the test db\n", 'deletes the whole custom option' );

    $result = run_perlc( 'config', '--lib', $lib_dir );
    is( $result->{exit},   0,                                    'perlc config alone exits 0' ) or diag $result->{stderr};
    is( $result->{stdout}, "--testdb  # Point to the test db\n", 'and lists everything saved' );
};

subtest 'a custom option may be named with its dashes' => sub {
    my @cases = (
        {   test_name   => 'a flag',
            custom_args => [qw(--description Skip --ignore Soap::)],
            name        => 'no-soap',
            name_to_add => 'no-soap',
            delete_args => [qw(--ignore Soap::)],
        },
        {   test_name   => 'one taking a value',
            custom_args => [qw(--description Check --ignore NAMESPACE)],
            name        => 'skip-one',
            name_to_add => 'skip-one=NAMESPACE',
            delete_args => [qw(--ignore NAMESPACE)],
        },
    );

    plan 11 * @cases;

    for my $case (@cases) {
        my $args        = Local::NamedArgs->new(%$case);
        my $test_name   = $args->get_r('test_name');
        my $custom_args = $args->get_r('custom_args');
        my $name        = $args->get_r('name');
        my $name_to_add = $args->get_r('name_to_add');
        my $delete_args = $args->get_r('delete_args');

        $args->done;

        my $lib_dir        = make_lib_dir( \%files );
        my $dashed_lib_dir = make_lib_dir( \%files );

        # Each command without dashes, then with them, on lib dirs otherwise alike
        my @commands = (
            [ 'add',    $name_to_add, @$custom_args ],
            [ 'add',    $name,        qw(--ignore Legacy::) ],
            [ 'list',   $name ],
            [ 'delete', $name, @$delete_args ],
            [ 'delete', $name ],
        );

        for my $command (@commands) {
            my ( $action, $name_given, @options ) = @$command;

            my $result        = run_perlc( 'config', $action, $name_given,     '--lib', $lib_dir,        @options );
            my $dashed_result = run_perlc( 'config', $action, "--$name_given", '--lib', $dashed_lib_dir, @options );

            is( $dashed_result->{exit},   0,                 "$test_name: $action exits 0" ) or diag $dashed_result->{stderr};
            is( $dashed_result->{stdout}, $result->{stdout}, "$test_name: $action prints the same with dashes" );
        }

        is( $dashed_lib_dir->child('.perlcrc')->slurp_utf8,
            $lib_dir->child('.perlcrc')->slurp_utf8,
            "$test_name: saves the same with dashes"
          );
    }
};

subtest 'after the action, a perlc option is saved as a default' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%files );

    my $result = run_perlc( qw(config add --ign Soap::), '--lib', $lib_dir );
    is( $result->{exit},   0,                   'even abbreviated' ) or diag $result->{stderr};
    is( $result->{stdout}, "--ignore Soap::\n", 'under its full name' );
};

subtest 'mistakes in a config subcommand are explained' => sub {
    my @cases = (
        {   test_name        => 'a new name given with dashes',
            args             => [qw(config add --no-soap)],
            expected_message =>
                '--no-soap is neither a perlc option nor a saved custom option.  To add it, give a --description.',
        },
        {   test_name        => 'a new name taking a value given with dashes',
            args             => [qw(config add --db=DATABASE)],
            expected_message => '--db is neither a perlc option nor a saved custom option.  To add it, give a --description.',
        },
        {   test_name        => 'a mistyped option with =',
            args             => [qw(config add --ignroe=QA/)],
            expected_message => '--ignroe is neither a perlc option nor a saved custom option.  To add it, give a --description.',
        },
        {   test_name        => 'a mistyped option, then its value',
            args             => [qw(config add --ignroe QA/)],
            expected_message => '--ignroe is neither a perlc option nor a saved custom option.  To add it, give a --description.',
        },
        {   test_name        => 'a mistyped option to delete, then its value',
            args             => [qw(config delete --ignroe QA/)],
            expected_message => '--ignroe is neither a perlc option nor a saved custom option.',
        },
        {   test_name        => 'listing a name with dashes that is not saved',
            args             => [qw(config list --nope)],
            expected_message => '--nope is neither a perlc option nor a saved custom option.',
        },
        {   test_name        => 'a name with dashes after an unknown action',
            args             => [qw(config remove --no-soap)],
            expected_message => 'Unknown config action: remove.  It may be add, delete or list.',
        },
        {   test_name        => 'a name with dashes without an action',
            args             => [qw(config --no-soap)],
            expected_message => 'Unknown option: no-soap',
        },
        {   test_name        => 'a name with dashes after the options',
            args             => [qw(config add --ignore Foo --no-soap)],
            expected_message => 'Unknown option: no-soap',
        },
        {   test_name        => 'a name with three dashes',
            args             => [qw(config add ---no-soap --description x)],
            expected_message => 'The custom option -no-soap may only contain letters, numbers, underscores, and dashes, '
                . 'and must not start with a dash or underscore.',
        },
        {   test_name        => 'a name after the options',
            args             => [qw(config add --ignore Foo no-soap)],
            expected_message => "Unknown argument: no-soap",
        },
        {   test_name        => 'a --description without a name',
            args             => [qw(config add --description x)],
            expected_message => '--description is only for perlc config add <name>.',
        },
        {   test_name        => 'a --description when compile checking',
            args             => [qw(--description x)],
            expected_message => '--description is only for perlc config add <name>.',
            help_command     => 'perlc --help',
        },
        {   test_name        => 'listing a custom option that is not saved',
            args             => [qw(config list nope)],
            expected_message => '--nope is neither a perlc option nor a saved custom option.',
        },
        {   test_name        => 'deleting a custom option that is not saved',
            args             => [qw(config delete nope)],
            expected_message => '--nope is neither a perlc option nor a saved custom option.',
        },
        {   test_name        => 'a name that is not saved, before an unknown option',
            args             => [qw(config delete nope --bogus)],
            expected_message => '--nope is neither a perlc option nor a saved custom option.',
        },
        {   test_name        => 'a custom option named config',
            args             => [qw(config add config --description x)],
            expected_message => 'The custom option config conflicts with the perlc config subcommand.',
        },
        {   test_name        => 'a custom option named for an abbreviation of an option',
            args             => [qw(config add verb --description x)],
            expected_message => 'The custom option verb conflicts with the existing --verbose.',
        },
    );

    plan 2 * @cases;

    my $lib_dir = make_lib_dir( \%files );

    for my $case (@cases) {
        my $named_args       = Local::NamedArgs->new(%$case);
        my $test_name        = $named_args->get_r('test_name');
        my $args             = $named_args->get_r('args');
        my $expected_message = $named_args->get_r('expected_message');
        my $help_command     = $named_args->get_o( 'help_command', 'perlc config --help' );

        $named_args->done;

        my $result = run_perlc( @$args, '--lib', $lib_dir );

        is( $result->{exit}, 2, "$test_name: is a usage error" );
        is( $result->{stderr},
            "$expected_message\n\nRun $help_command for usage.\n",
            "$test_name: says why, then where the usage is"
          );
    }
};
