#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 2;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

my %files = (
    'Foo.pm'        => "package Foo;\nuse strict;\nuse warnings;\n1;\n",
    'Legacy/Old.pm' => "package Legacy::Old;\nuse strict;\nuse warnings;\n1;\n",
    'Soap/Slow.pm'  => "package Soap::Slow;\nuse strict;\nuse warnings;\n1;\n",
);

subtest 'a custom option that takes a value' => sub {
    plan 24;

    my $lib_dir = make_lib_dir( \%files );

    my $result = run_perlc(
        qw(config add skip=NAMESPACE),
        '--lib',    $lib_dir, '--description', 'Skip a namespace',
        '--ignore', 'NAMESPACE::'
    );
    is( $result->{exit},   0, 'saved, though NAMESPACE:: matches nothing' ) or diag $result->{stderr};
    is( $result->{stdout}, "--skip=NAMESPACE  # Skip a namespace\n    --ignore NAMESPACE::\n", 'listed as taking a value' );

    $result = run_script_only( $lib_dir, '--skip', 'Soap', '--skip', 'Legacy' );
    is( $result->{exit}, 0,       'given twice' );
    is( $result->{used}, ['Foo'], 'fills in each value, each use merged separately' );

    $result = run_perlc( '--lib', $lib_dir, '--skip', 'Nope' );
    is( $result->{exit}, 2, 'a value filled in is checked' );
    like( $result->{stderr}, qr/\A--ignore Nope:: does not match anything/, 'as if given itself' );

    $result = run_perlc( '--lib', $lib_dir, '--skip' );
    is( $result->{exit}, 2, 'the value is required' );
    like( $result->{stderr}, qr/\AOption skip requires an argument\n/, 'says so' );

    $result = run_perlc( qw(config add skip), '--lib', $lib_dir, '--ignore', 'Foo' );
    is( $result->{stdout},
        "--skip=NAMESPACE  # Skip a namespace\n    --ignore NAMESPACE::\n    --ignore Foo\n",
        'the plain name adds to it as saved'
      );

    $result = run_perlc( qw(config add skip=PACKAGE), '--lib', $lib_dir, '--ignore', 'PACKAGE' );
    is( $result->{exit}, 2, 'its value token is set only when created' );
    my $expected_message = 'The custom option skip is saved as --skip=NAMESPACE.  To change that, delete it and add it again.';
    is( $result->{stderr},
        "$expected_message\n\nRun perlc config --help for usage.\n",
        'says how to change it, then where the usage is'
      );

    $result = run_perlc( qw(config add skip=NAMESPACE), '--lib', $lib_dir, '--ignore', 'NAMESPACE' );
    is( $result->{stdout},
        "--skip=NAMESPACE  # Skip a namespace\n    --ignore NAMESPACE::\n    --ignore Foo\n    --ignore NAMESPACE\n",
        'the same value token again adds to it'
      );

    $result
        = run_perlc( qw(config delete skip=NAMESPACE), '--lib', $lib_dir, '--ignore', 'NAMESPACE::', '--ignore', 'NAMESPACE' );
    is( $result->{exit},   0,                                                          'deleting every use of the value token' );
    is( $result->{stdout}, "--skip=NAMESPACE  # Skip a namespace\n    --ignore Foo\n", 'is allowed' );

    # Not the value token, so checked as given
    $result = run_perlc( qw(config add skip), '--lib', $lib_dir, '--ignore', 'NAMESPACES' );
    is( $result->{exit}, 2, 'the value token starting a longer word is left alone' );
    like( $result->{stderr}, qr/\A--ignore NAMESPACES does not match anything/, 'so is checked' );

    $result = run_perlc( qw(config add skip), '--lib', $lib_dir, '--ignore', 'MY_NAMESPACE' );
    is( $result->{exit}, 2, 'as is the value token ending one' );
    like( $result->{stderr}, qr/\A--ignore MY_NAMESPACE does not match anything/, 'checked too' );

    $result = run_perlc(
        qw(config add shuffle=SEED),
        '--lib',    $lib_dir, '--description', 'Shuffle with a seed',
        '--plugin', 'App::perlc::Plugin::NotThere=SEED'
    );
    like( $result->{stderr}, qr/\ACould not load --plugin App::perlc::Plugin::NotThere:/, 'a plugin is still loaded when saved' );

    run_perlc(
        qw(config add shuffle=SEED),
        '--lib',    $lib_dir, '--description', 'Shuffle with a seed',
        '--plugin', 'App::perlc::Plugin::SortShuffle=SEED'
    );
    $result = run_perlc( '--lib', $lib_dir, '--shuffle', 'x' );
    like( $result->{stderr}, qr/the seed must be a whole number/, 'but its configuration is checked once filled in' );

    run_perlc(
        qw(config add seed=SEED),
        '--lib', $lib_dir, '--description', 'Seed the shuffle',
        '--env-override-json', '{"PERLC_SEED":"SEED"}'
    );
    $result = run_perlc( qw(config add seed), '--lib', $lib_dir, '--plugin', 'App::perlc::Plugin::SortShuffle=SEED' );
    is( $result->{exit}, 0, 'the plain name skips checking what holds its saved value token' ) or diag $result->{stderr};
    is( $result->{stdout},
        "--seed=SEED  # Seed the shuffle\n"
            . "    --env-override-json '{\"PERLC_SEED\":\"SEED\"}'\n"
            . "    --plugin App::perlc::Plugin::SortShuffle=SEED\n",
        'and adds it'
      );

    run_perlc( qw(config add id=ID), '--lib', $lib_dir, '--description', 'Name the script', '--script-id', 'ID' );
    $result = run_perlc( '--lib', $lib_dir, '--id', "config_$$", '--script-only' );
    is( $result->{exit}, 0, 'a value fills in a scalar option' ) or diag $result->{stderr};
    chomp( my $script_path = $result->{stdout} );
    my $script = Path::Tiny::path($script_path);
    is( $script->basename, "perlc_config_$$.pl", 'replacing the value token in it' );
    $script->remove;
};

subtest 'mistakes in a config subcommand are explained' => sub {
    my @cases = (
        {   test_name        => 'a value token that is not all caps',
            args             => [qw(config add db=database --description x)],
            expected_message => 'In db=database, the value token must be an all-caps word, such as VALUE.',
        },
        {   test_name        => 'a value token left out',
            args             => [qw(config add db= --description x)],
            expected_message => 'In db=, the value token must be an all-caps word, such as VALUE.',
        },
        {   test_name        => 'a value token no option saved uses, as when mistyped',
            args             => [ qw(config add db=DATABASE --description x --env-override-json), q({"DB":"DATBASE"}) ],
            expected_message => 'No option saved behind --db=DATABASE uses DATABASE.',
        },
        {   test_name        => 'a value token no option saved uses, before a plugin checks the mistyped one',
            args             => [ qw(config add rnd=SEED --description x --plugin), 'App::perlc::Plugin::SortShuffle=SEDE' ],
            expected_message => 'No option saved behind --rnd=SEED uses SEED.',
        },
    );

    plan 2 * @cases;

    my $lib_dir = make_lib_dir( \%files );

    for my $case (@cases) {
        my $test_name        = delete $case->{test_name}        // confess 'test_name is required';
        my $args             = delete $case->{args}             // confess 'args is required';
        my $expected_message = delete $case->{expected_message} // confess 'expected_message is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( @$args, '--lib', $lib_dir );

        is( $result->{exit}, 2, "$test_name: is a usage error" );
        is( $result->{stderr},
            "$expected_message\n\nRun perlc config --help for usage.\n",
            "$test_name: says why, then where the usage is"
          );
    }
};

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
