#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 5;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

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
        "The custom option no-soap is new, so needs a --description.\n\nRun perlc config --help for usage.\n",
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
    my $script = Path::Tiny::path($script_path);
    my @used   = $script->slurp_utf8 =~ /^.* use (\S+) \(\);/mg;
    is( \@used, [qw(Foo Legacy::Old)], 'and applies its --ignore' );
    $script->remove;

    $result = run_perlc( '--lib', $lib_dir, '--no-soa', '--script-only', '--script-id', "config_$$" );
    is( $result->{exit}, 0, 'the custom option may be abbreviated' ) or diag $result->{stderr};

    chomp( $script_path = $result->{stdout} );
    $script = Path::Tiny::path($script_path);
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

    my @saved_names = $lib_dir->child('.perlcrc')->slurp_utf8 =~ /^    name: (\S+)$/mg;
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

subtest 'mistakes in a config subcommand are explained' => sub {
    my @cases = (
        {   test_name        => 'a name given with dashes',
            args             => [qw(config add --no-soap)],
            expected_message => "Unknown option: no-soap",
        },
        {   test_name        => 'a name taking a value given with dashes',
            args             => [qw(config add --db=DATABASE)],
            expected_message => "Unknown option: db",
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
            expected_message => 'The custom option nope is not saved.',
        },
        {   test_name        => 'deleting a custom option that is not saved',
            args             => [qw(config delete nope)],
            expected_message => 'The custom option nope is not saved.',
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
