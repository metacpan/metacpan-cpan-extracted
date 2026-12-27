#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 11;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::CLI;
use App::perlc::Perlcrc;
use App::perlc::UsageError;

use Local::NamedArgs;
use Local::PerlcTest qw(make_lib_dir);

# Lib dir's .perlcrc, for the second pass: custom options no-soap and db=DATABASE
my $PERLCRC = do {
    my $perlcrc_content = <<'END_OF_PERLCRC';
custom_options:
  - name: no-soap
    description: Skip Soap
    default_cli:
      ignore:
        - 'Soap::'
  - name: db
    description: Use a db
    value_token: DATABASE
    default_cli:
      plugin:
        - 'My::Setup=DATABASE'
END_OF_PERLCRC

    App::perlc::Perlcrc->new( dir => make_lib_dir( { '.perlcrc' => $perlcrc_content } ) )->load;
};

subtest 'parses options and aliases' => sub {
    plan 6;

    my $cli = second_pass_cli(
        qw(
            --ignore Foo:: -i Bar.pm
            --isolated-namespace QA::
            --script-id branch
            --lib /lib
            --script-only
            --warn-with-stack-trace
        )
    );

    is( $cli->ignore,             [qw(Foo:: Bar.pm)], '--ignore and -i' );
    is( $cli->isolated_namespace, ['QA::'],           '--isolated-namespace' );
    is( $cli->script_id,          'branch',           '--script-id' );
    is( $cli->lib_dir,            '/lib',             '--lib' );
    ok( $cli->script_only,           '--script-only' );
    ok( $cli->warn_with_stack_trace, '--warn-with-stack-trace' );
};

subtest 'the first pass, without the .perlcrc, passes over what it does not use' => sub {
    my @cases = (
        {   test_name => 'custom options and arguments',
            argv      => [qw(--no-soap --lib a/lib --db reporting stray)],
        },
        {   test_name => 'an option given more than once',
            argv      => [qw(--script-id x --script-id y --lib a/lib)],
        },
        {   test_name => 'an empty value',
            argv      => [ '--ignore', '', '--lib', 'a/lib' ],
        },
        {   test_name => 'an option missing its value',
            argv      => [qw(--ignore= --lib a/lib --script-id)],
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $argv      = $args->get_r('argv');

        $args->done;

        is( first_pass_cli(@$argv)->lib_dir, 'a/lib', "$test_name: --lib is read" );
    }
};

subtest 'the first pass validates what it uses' => sub {
    my @cases = (
        {   test_name      => 'more than one --lib',
            argv           => [qw(--lib a/lib --lib b/lib)],
            expected_error => '--lib given more than once',
        },
        {   test_name      => 'an empty --lib, even beside --help',
            argv           => [ '--lib', '', '--help' ],
            expected_error => 'The --lib is empty',
        },
        {   test_name      => 'an empty --description',
            argv           => [ qw(config add soap --description), '' ],
            expected_error => 'The --description is empty',
        },
        {   test_name      => '--lib= without a value, even beside --help',
            argv           => [qw(--lib= --help)],
            expected_error => 'Option lib requires an argument',
        },
        {   test_name      => '--lib last, without a value',
            argv           => [qw(--help --lib)],
            expected_error => 'Option lib requires an argument',
        },
        {   test_name      => '--description= without a value',
            argv           => [qw(config add soap --description= --ignore A::)],
            expected_error => 'Option description requires an argument',
        },
        {   test_name      => '--description last, without a value',
            argv           => [qw(config add soap --ignore A:: --description)],
            expected_error => 'Option description requires an argument',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args           = Local::NamedArgs->new(%$case);
        my $test_name      = $args->get_r('test_name');
        my $argv           = $args->get_r('argv');
        my $expected_error = $args->get_r('expected_error');

        $args->done;

        my $error = dies { first_pass_cli(@$argv) };

        is( App::perlc::UsageError->caught($error) && "$error", $expected_error, "$test_name: usage error" );
    }
};

subtest 'with the .perlcrc, every argument is parsed' => sub {
    my @cases = (
        {   test_name               => 'a custom option',
            argv                    => [qw(--no-soap --ignore Foo::)],
            expected_custom_options => [ { name => 'no-soap', value => 1 } ],
        },
        {   test_name               => 'a custom option abbreviated',
            argv                    => [qw(--no-so)],
            expected_custom_options => [ { name => 'no-soap', value => 1 } ],
        },
        {   test_name               => 'a custom option taking a value, in the order given',
            argv                    => [qw(--db reporting --no-soap --db=test)],
            expected_custom_options =>
                [ { name => 'db', value => 'reporting' }, { name => 'no-soap', value => 1 }, { name => 'db', value => 'test' } ],
        },
        {   test_name               => 'no custom option given',
            argv                    => [qw(--ignore Foo::)],
            expected_custom_options => [],
        },
        {   test_name      => 'an unknown option',
            argv           => [qw(--no-sop)],
            expected_error => 'Unknown option: no-sop',
        },
        {   test_name      => 'a custom option in the wrong case',
            argv           => [qw(--No-Soap)],
            expected_error => 'Unknown option: No-Soap',
        },
        {   test_name      => 'a custom option with one dash, read as bundled flags',
            argv           => [qw(-no-soap)],
            expected_error => "Unknown option: n\nUnknown option: o\nUnknown option: soap",
        },
        {   test_name      => 'a custom option missing its value',
            argv           => [qw(--db)],
            expected_error => 'Option db requires an argument',
        },
        {   test_name      => 'an ambiguous abbreviation',
            argv           => [qw(--no-s)],
            expected_error => 'Option no-s is ambiguous (no-script-only, no-soap)',
        },
        {   test_name      => 'arguments left over',
            argv           => [qw(--verbose stray more)],
            expected_error => "Unknown argument: stray\nUnknown argument: more",
        },
        {   test_name      => 'config after an option',
            argv           => [qw(--verbose config add)],
            expected_error => 'The config subcommand comes first: perlc config ...',
        },
        {   test_name      => 'a name after the options of perlc config',
            argv           => [qw(config add --ignore A:: no-soap)],
            expected_error => 'Unknown argument: no-soap',
        },
        {   test_name               => 'a custom option given to perlc config, its name to act on',
            argv                    => [qw(config add --no-soap)],
            expected_custom_options => [],
        },
        {   test_name      => 'a custom option after the options of perlc config',
            argv           => [qw(config add --ignore A:: --no-soap)],
            expected_error => 'Unknown option: no-soap',
        },
        {   test_name      => 'an option holding one value, given twice',
            argv           => [qw(--lib a/lib --lib b/lib)],
            expected_error => '--lib given more than once',
        },
        {   test_name      => 'an option holding one value, given three times, said once',
            argv           => [qw(--script-id x --script-id=y --script-id z)],
            expected_error => '--script-id given more than once',
        },
        {   test_name      => 'perlc config\'s option holding one value, given twice',
            argv           => [qw(config add --description a --description b)],
            expected_error => '--description given more than once',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args                    = Local::NamedArgs->new(%$case);
        my $test_name               = $args->get_r('test_name');
        my $argv                    = $args->get_r('argv');
        my $expected_custom_options = $args->get_o('expected_custom_options');
        my $expected_error          = $args->get_o('expected_error');

        $args->done;

        if ( defined $expected_error ) {
            my $error = dies { second_pass_cli(@$argv) };

            is( App::perlc::UsageError->caught($error) && "$error", $expected_error, "$test_name: usage error" );
        } else {
            my $cli = second_pass_cli(@$argv);

            is( $cli->given_custom_options, $expected_custom_options, "$test_name: custom options given" );
        }
    }
};

subtest 'specified_savable_options' => sub {
    plan 1;

    my @names = map { $_->name } second_pass_cli(qw(--ignore Foo:: --verbose --script-id x))->specified_savable_options;

    is( \@names, [qw(ignore script_id)], 'only the given savable options, by name' );
};

subtest merge_cli => sub {
    plan 4;

    my $base = App::perlc::CLI->new;
    $base->merge_cli( second_pass_cli(qw(--ignore A:: --ignore B:: --script-id first)) );
    $base->merge_cli( second_pass_cli(qw(--ignore B:: --ignore C:: --ignore C:: --script-id second)) );

    is( $base->ignore,    [qw(A:: B:: B:: C:: C::)], 'arrays append, repeats kept' );
    is( $base->script_id, 'second',                  'a later scalar replaces' );

    my $savable = App::perlc::CLI->new( is_savable => 1 );
    $savable->merge_cli( second_pass_cli(qw(--ignore A:: --ignore B::)) );
    $savable->merge_cli( second_pass_cli(qw(--ignore B:: --ignore C:: --ignore C::)) );

    is( $savable->ignore, [qw(A:: B:: C::)], 'savable arrays append, skipping values already present' );

    my $saved_with_repeat = App::perlc::CLI->FROM_HASH( { ignore => [qw(A:: B:: A::)] }, '.perlcrc', 'default_cli' );
    $saved_with_repeat->merge_cli( second_pass_cli(qw(--ignore C::)) );

    is( $saved_with_repeat->ignore, [qw(A:: B:: C::)], 'a repeat already saved, as by hand, is dropped' );
};

subtest remove_cli => sub {
    plan 2;

    my $base = App::perlc::CLI->new;
    $base->merge_cli( second_pass_cli(qw(--ignore A:: --ignore B:: --script-id first)) );
    $base->remove_cli( second_pass_cli(qw(--ignore A:: --script-id first)) );

    is( $base->ignore, ['B::'], 'only the given array value is removed' );
    ok( !defined $base->script_id, 'the scalar is cleared' );
};

subtest 'TO_HASH and FROM_HASH round trip' => sub {
    plan 3;

    my $hash = second_pass_cli( qw(--ignore A:: --env-override-json), '{"K":"v"}' )->TO_HASH;

    is( $hash,
        {   ignore            => ['A::'],
            env_override_json => ['{"K":"v"}'],
        },
        'only the given savable options',
      );

    my $loaded = App::perlc::CLI->FROM_HASH( $hash, '.perlcrc', 'default_cli' );

    ok( $loaded->is_savable, 'loaded as savable' );
    is( $loaded->TO_HASH, $hash, 'round trips' );
};

subtest format_savable => sub {
    plan 1;

    my $cli = second_pass_cli( qw(--ignore A:: --ignore B:: --env-override-json), '{"K":"v"}' );

    is( $cli->format_savable, <<'END_OF_FORMAT', 'one option per line, shell quoted' );
--env-override-json '{"K":"v"}'
--ignore A::
--ignore B::
END_OF_FORMAT
};

subtest 'the help flag is read without the .perlcrc, without exiting' => sub {
    my @cases = (
        { argv => ['--help'],                            help => 1, name        => '--help' },
        { argv => ['-?'],                                help => 1, name        => '-?' },
        { argv => ['-h'],                                help => 1, name        => '-h' },
        { argv => ['--usage'],                           help => 1, name        => '--usage' },
        { argv => ['--hel'],                             help => 1, name        => 'abbreviated' },
        { argv => [qw(--lib /lib --help)],               help => 1, lib_dir     => '/lib', name => 'keeping --lib' },
        { argv => [qw(--ignore A:: --help --script-id)], help => 1, name        => 'beside an option missing its value' },
        { argv => [qw(--ignore A::)],                    help => 0, name        => 'not given' },
        { argv => [qw(-- --help)],                       help => 0, name        => 'after the -- terminator' },
        { argv => ['--description=--help'],              help => 0, description => '--help', name => 'as an attached value' },
        { argv => [qw(--description --help)],            help => 0, description => '--help', name => 'as a separate value' },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args = Local::NamedArgs->new(%$case);
        my $name = $args->get_r('name');
        my $argv = $args->get_r('argv');
        my $help = $args->get_r('help');

        # Optional: attributes expected besides the help flag
        my %expected_attributes;
        $expected_attributes{lib_dir}     = $args->get_r('lib_dir')     if exists $case->{lib_dir};
        $expected_attributes{description} = $args->get_r('description') if exists $case->{description};

        $args->done;

        subtest $name => sub {
            plan 1 + keys %expected_attributes;

            my $cli = first_pass_cli(@$argv);

            is( !!$cli->help, !!$help, $help ? 'help set' : 'help not set' );

            for my $attribute ( sort keys %expected_attributes ) {
                is( $cli->$attribute, $expected_attributes{$attribute}, $attribute );
            }
        };
    }
};

subtest 'the config subcommand takes its words before the options' => sub {
    my @cases = (
        {   test_name              => 'config alone lists',
            argv                   => [qw(config)],
            expected_config_action => 'list',
            expected_custom_option => undef,
        },
        {   test_name              => 'an action',
            argv                   => [qw(config add --ignore A::)],
            expected_config_action => 'add',
            expected_custom_option => undef,
        },
        {   test_name              => 'an action and a custom option name',
            argv                   => [qw(config delete no-soap --ignore A::)],
            expected_config_action => 'delete',
            expected_custom_option => 'no-soap',
        },
        {   test_name              => 'options, then list',
            argv                   => [qw(config --lib lib)],
            expected_config_action => 'list',
            expected_custom_option => undef,
        },
        {   test_name              => 'a name after the options is no custom option',
            argv                   => [qw(config add --ignore A:: no-soap)],
            expected_config_action => 'add',
            expected_custom_option => undef,
        },
        {   test_name              => 'an unknown action is taken as given',
            argv                   => [qw(config frob)],
            expected_config_action => 'frob',
            expected_custom_option => undef,
        },
        {   test_name              => 'config after an option is no subcommand',
            argv                   => [qw(--verbose config add)],
            expected_config_action => undef,
            expected_custom_option => undef,
        },
        {   test_name              => 'config as an option value is no subcommand',
            argv                   => [qw(--ignore config)],
            expected_config_action => undef,
            expected_custom_option => undef,
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args                   = Local::NamedArgs->new(%$case);
        my $test_name              = $args->get_r('test_name');
        my $argv                   = $args->get_r('argv');
        my $expected_config_action = $args->get_o('expected_config_action');
        my $expected_custom_option = $args->get_o('expected_custom_option');

        $args->done;

        my $cli = first_pass_cli(@$argv);

        is( $cli->config_action, $expected_config_action, "$test_name: config_action" );
        is( $cli->custom_option, $expected_custom_option, "$test_name: custom_option" );
    }
};

# App::perlc::CLI parsed from @argv without the .perlcrc
sub first_pass_cli {
    my @argv = @_;

    return App::perlc::CLI->new_from_argv( argv => \@argv );
}

# App::perlc::CLI parsed from @argv with $PERLCRC's custom options
sub second_pass_cli {
    my @argv = @_;

    return App::perlc::CLI->new_from_argv( argv => \@argv, perlcrc => $PERLCRC );
}
