#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 3;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
    temp_dir
);

# Plugins in the lib dir, given with --plugin: Logger prints each package
# on_runtime_require is given, and the package being checked; Unlisted
# implements on_runtime_require but lists no hooks
my %plugins = (
    'Logger.pm' => <<'END_OF_PM',
package Logger;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_require {
    my ( $self, $file_being_checked, $required_file ) = @_;
    my $pkg_being_checked = $file_being_checked ? $file_being_checked->pkg : 'nothing';
    print STDERR "on_runtime_require @{[ $required_file->pkg ]} while checking $pkg_being_checked\n";
}
1;
END_OF_PM
    'Unlisted.pm' => <<'END_OF_PM',
package Unlisted;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_require { die "Unlisted on_runtime_require called\n" }
sub runtime_hooks { return }
1;
END_OF_PM
);

subtest 'on_runtime_require is given each require of a .pm file in the lib dir' => sub {
    plan 2;

    # App loads Base through parent.pm, which the plugins loaded first.  The
    # setup file loads Base before any package is checked.
    my $lib_dir = make_lib_dir(
        {   %plugins,
            'App.pm'   => "package App;\nuse strict;\nuse warnings;\nuse parent 'Base';\n1;\n",
            'Base.pm'  => "package Base;\nuse strict;\nuse warnings;\n1;\n",
            'setup.pl' => "require Base;\n1;\n",
        }
    );

    my $result = run_perlc( '--lib', $lib_dir, '--plugin', 'Logger', '--ignore', 'Unlisted', '--setup-do', 'setup.pl' );

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};

    my @on_runtime_require_lines = grep {/^on_runtime_require /} split /\n/, $result->{stderr};

    # Base by the setup file, by App's use parent, then by its own use, each
    # time already loaded
    my @expected_on_runtime_require_lines = (
        'on_runtime_require Base while checking nothing',
        'on_runtime_require App while checking App',
        'on_runtime_require Base while checking App',
        'on_runtime_require Base while checking Base',
        'on_runtime_require Logger while checking Logger',
    );

    is( \@on_runtime_require_lines,
        \@expected_on_runtime_require_lines,
        'in load order, through parent.pm, with the package being checked, never a module outside the lib dir'
      );
};

subtest 'require is overridden only for a plugin listing on_runtime_require' => sub {
    my @cases = (
        {   test_name           => 'no plugins',
            options             => [],
            expected_overridden => 0,
        },
        {   test_name => 'every built-in plugin with a runtime hook',
            options   => [
                '--verbose',
                '--warn-with-stack-trace',
                '--fake-missing-cpan'  => 'Not::Installed::Yet',
                '--env-override-json'  => '{"PERLC_TEST_ENV":"on"}',
                '--isolated-namespace' => 'QA::',
            ],
            expected_overridden => 0,
        },
        {   test_name           => 'a plugin implementing on_runtime_require without listing it',
            options             => [ '--plugin' => 'Unlisted' ],
            expected_overridden => 0,
        },
        {   test_name           => 'a plugin listing on_runtime_require',
            options             => [ '--plugin' => 'Logger' ],
            expected_overridden => 1,
        },
    );

    plan 2 * @cases;

    my $lib_dir = make_lib_dir(
        {   %plugins,
            'NotOverridden.pm' => <<'END_OF_PM',
package NotOverridden;
use strict;
use warnings;
BEGIN { die "CORE::GLOBAL::require is overridden\n" if defined &CORE::GLOBAL::require }
1;
END_OF_PM
            'QA/Helper.pm' => "package QA::Helper;\nuse strict;\nuse warnings;\n1;\n",
        }
    );

    for my $case (@cases) {
        my $test_name           = delete $case->{test_name}           // confess 'test_name is required';
        my $options             = delete $case->{options}             // confess 'options is required';
        my $expected_overridden = delete $case->{expected_overridden} // confess 'expected_overridden is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( '--lib', $lib_dir, @$options );

        is( $result->{exit} ? 0 : 1, $expected_overridden ? 0 : 1, "$test_name: passes only when not overridden" )
            or diag $result->{stderr};
        is( $result->{stderr} =~ /^CORE::GLOBAL::require is overridden$/m ? 1 : 0,
            $expected_overridden, "$test_name: overridden only for a plugin listing on_runtime_require" );
    }
};

subtest 'something else already overriding require is an error' => sub {
    plan 2;

    my $lib_dir = make_lib_dir( \%plugins );

    # Loaded into every perl, as a debugger or profiler might be
    my $override_dir = temp_dir('override');
    $override_dir->child('Override.pm')
        ->spew_utf8("package Override;\n*CORE::GLOBAL::require = sub { CORE::require( \$_[0] ) };\n1;\n");

    local $ENV{PERL5OPT} = "-I$override_dir -MOverride";

    my $result = run_perlc( '--lib', $lib_dir, '--plugin', 'Logger' );

    isnt( $result->{exit}, 0, 'fails' );

    my $expected_error
        = "A plugin's on_runtime_require hook can't be called, as something already overrides CORE::GLOBAL::require.\n";

    like( $result->{stderr}, qr/^\Q$expected_error\E/m, 'explains why' );
};
