#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 4;

use Capture::Tiny qw(capture_stdout);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::LibPath;
use App::perlc::Plugin::Verbose;
use App::perlc::Runtime;

use Local::NamedArgs;
use Local::PerlcTest qw(make_lib_dir);

# Lib dir of plugins that print each hook they're given, as First and Second.
# Unlisted implements the hooks too, but lists none in runtime_hooks.
my $recorder_lib_dir = make_lib_dir(
    {   'Recorder/First.pm'    => recorder_plugin('First'),
        'Recorder/Second.pm'   => recorder_plugin('Second'),
        'Recorder/Unlisted.pm' => recorder_plugin( 'Unlisted', 'sub runtime_hooks { return }' ),
    }
);

subtest 'new([invalid args])' => sub {
    my @cases = (
        {   test_name => 'an unrecognized parameter',
            args      => [
                script_file   => $0,
                lib_dir       => "$recorder_lib_dir",
                given_lib_dir => 'lib',
                package_count => 0,
                hooks         => [],
                plugins       => [],
                extra         => 1
            ],
            expected_message => 'Unrecognized parameters: extra',
        },
        {   test_name => 'no script_file',
            args => [ lib_dir => "$recorder_lib_dir", given_lib_dir => 'lib', package_count => 0, hooks => [], plugins => [] ],
            expected_message => 'script_file is required',
        },
        {   test_name        => 'no lib_dir',
            args             => [ script_file => $0, given_lib_dir => 'lib', package_count => 0, hooks => [], plugins => [] ],
            expected_message => 'lib_dir is required',
        },
        {   test_name => 'no given_lib_dir',
            args      => [ script_file => $0, lib_dir => "$recorder_lib_dir", package_count => 0, hooks => [], plugins => [] ],
            expected_message => 'given_lib_dir is required',
        },
        {   test_name => 'no package_count',
            args => [ script_file => $0, lib_dir => "$recorder_lib_dir", given_lib_dir => 'lib', hooks => [], plugins => [] ],
            expected_message => 'package_count is required',
        },
        {   test_name => 'no hooks',
            args      =>
                [ script_file => $0, lib_dir => "$recorder_lib_dir", given_lib_dir => 'lib', package_count => 0, plugins => [] ],
            expected_message => 'hooks is required',
        },
        {   test_name => 'no plugins',
            args      =>
                [ script_file => $0, lib_dir => "$recorder_lib_dir", given_lib_dir => 'lib', package_count => 0, hooks => [] ],
            expected_message => 'plugins is required',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $named_args       = Local::NamedArgs->new(%$case);
        my $test_name        = $named_args->get_r('test_name');
        my $args             = $named_args->get_r('args');
        my $expected_message = $named_args->get_r('expected_message');

        $named_args->done;

        my $error     = dies { App::perlc::Runtime->new(@$args) };
        my ($message) = split /\n/, $error || '';

        like( $message, qr/\A\Q$expected_message\E[ ]at[ ]/x, "$test_name: confesses" );
    }
};

subtest 'new(script_file => ?, lib_dir => ?, given_lib_dir => ?, package_count => ?, hooks => ?, plugins => ?)' => sub {
    plan 4;

    my $verbose = bless { config => [] }, 'App::perlc::Plugin::Verbose';

    App::perlc::Runtime->new(
        script_file   => $0,
        lib_dir       => "$recorder_lib_dir",
        given_lib_dir => 'lib',
        package_count => 0,
        hooks         => [qw(on_runtime_setup on_runtime_namespace_start)],
        plugins       => [ $verbose, bless( { config => [] }, 'Recorder::First' ) ],
    );

    is( App::perlc::LibPath::lib_path(),       "$recorder_lib_dir", 'sets the lib path, as passed' );
    is( App::perlc::LibPath::given_lib_path(), 'lib',               'and the given lib path' );
    ref_is( App::perlc::Plugin::Verbose->instance, $verbose, 'each plugin becomes its class instance' );
    ok( Recorder::First->can('on_runtime_setup'), "a plugin of the lib dir loads from it" );
};

subtest 'hooks call each plugin in order' => sub {
    plan 2;

    my $runtime = App::perlc::Runtime->new(
        script_file   => $0,
        lib_dir       => "$recorder_lib_dir",
        given_lib_dir => 'lib',
        package_count => 0,
        hooks         => [qw(on_runtime_setup on_runtime_namespace_start)],
        plugins       => [ bless( { config => [] }, 'Recorder::Second' ), bless( { config => [] }, 'Recorder::First' ) ],
    );

    my $setup_output     = capture_stdout { $runtime->on_runtime_setup };
    my $namespace_output = capture_stdout { $runtime->on_runtime_namespace_start('Recorder::') };

    is( $setup_output, "Second on_runtime_setup\nFirst on_runtime_setup\n", 'on_runtime_setup' );
    is( $namespace_output,
        "Second on_runtime_namespace_start Recorder::\nFirst on_runtime_namespace_start Recorder::\n",
        'on_runtime_namespace_start, given the namespace'
      );
};

subtest 'hooks call only the plugins listing them in runtime_hooks' => sub {
    plan 1;

    my $runtime = App::perlc::Runtime->new(
        script_file   => $0,
        lib_dir       => "$recorder_lib_dir",
        given_lib_dir => 'lib',
        package_count => 0,
        hooks         => [qw(on_runtime_setup on_runtime_namespace_start)],
        plugins       => [ bless( { config => [] }, 'Recorder::Unlisted' ), bless( { config => [] }, 'Recorder::First' ) ],
    );

    my $setup_output = capture_stdout { $runtime->on_runtime_setup };

    is( $setup_output, "First on_runtime_setup\n", 'not the plugin leaving it out' );
};

# Plugin Recorder::$name, printing each runtime hook it's given; $extra_code
# appended to its body
sub recorder_plugin {
    my ( $name, $extra_code ) = @_;

    $extra_code ||= '';

    my $plugin_code = <<"END_OF_PM";
package Recorder::$name;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_setup { print "$name on_runtime_setup\\n" }
sub on_runtime_namespace_start { print "$name on_runtime_namespace_start \@{[ \$_[1]->pkg ]}\\n" }
$extra_code
1;
END_OF_PM

    return $plugin_code;
}
