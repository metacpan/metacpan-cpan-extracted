#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use MooX::Cmd::Tester;    # before the application, to catch its exit

use FindBin qw($Bin);
use lib "$Bin/lib";

use GoApp;

{
    ## no critic qw(ProhibitMultiplePackages)
    package OwnBaseApp;
    use Moo;
    use MooX::Cmd;

    # may be called on the class and on an object
    around _build_command_base => sub { 'GoApp::Cmd' };

    package CtorApp;
    use Moo;
    use MooX::Cmd execute_from_new => 0;

    sub execute { return 'app' }

    # composes the role, but its creation method does not exist
    package CtorApp::Cmd::runs;
    use Moo;
    with 'MooX::Cmd::Role';

    our @GOT;

    sub _build_command_creation_method_name { return 'missing' }
    sub _build_command_execute_from_new     { return 1 }
    sub _build_command_execute_method_name  { return 'run' }

    sub run { @GOT = @_; return 'ran' }

    package CtorApp::Cmd::waits;
    use Moo;
    with 'MooX::Cmd::Role';

    our $COUNT = 0;

    sub _build_command_creation_method_name { return 'missing' }

    sub execute { $COUNT++; return 'waited' }

    package CtorRunApp;
    use Moo;
    use MooX::Cmd;

    sub execute { return 'app' }
}

# they live in this file, so there is nothing to load
$INC{"CtorApp/Cmd/$_.pm"} = __FILE__ for qw(runs waits);

my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

my @go_commands = qw(both neither onlyexecute onlygo);

subtest 'command_base and command_commands of an object made with new' => sub {
    is(GoApp->_build_command_base,      'GoApp::Cmd', 'the builder on the class');
    is(GoApp->new->_build_command_base, 'GoApp::Cmd', 'the builder on an object');
    is(GoApp->new->command_base,        'GoApp::Cmd', 'command_base');
    is_deeply([sort keys %{GoApp->new->command_commands}],      \@go_commands, 'command_commands');
    is_deeply([sort keys %{OwnBaseApp->new->command_commands}], \@go_commands, 'with an overridden builder');
    is_deeply([sort keys %{CtorApp->new(command_base => 'GoApp::Cmd')->command_commands}],
        \@go_commands, 'with a command_base given to new');
};

subtest 'command_commands given without command_base' => sub {
    local @ARGV = ('onlygo');
    @warnings = ();
    my $app = GoApp->new_with_cmd(command_commands => {onlygo => 'GoApp::Cmd::onlygo'});
    is($app->command_name, 'onlygo',     'command_name');
    is($app->command_base, 'GoApp::Cmd', 'command_base');
    is_deeply(\@warnings, [], 'no warnings');
};

my %commands = (
    command_base     => 'CtorApp::Cmd',
    command_commands => {map { $_ => "CtorApp::Cmd::$_" } qw(runs waits)},
);

subtest 'a role class without its creation method runs when it says so' => sub {
    for my $class (qw(CtorApp CtorRunApp))
    {
        local @ARGV                    = qw(runs a b);
        local @CtorApp::Cmd::runs::GOT = ();
        my $app = eval { $class->new_with_cmd(%commands) };
        is($@, '', "$class: no error") or next;
        is_deeply($app->execute_return, ['ran'], "$class: the return value");
        my ($self, $args, $chain) = @CtorApp::Cmd::runs::GOT;
        is($self, $app->command_chain_end, "$class: called on the command");
        is_deeply($args,                         [qw(a b)],                      "$class: the arguments");
        is_deeply([map { ref } @{$chain || []}], [$class, 'CtorApp::Cmd::runs'], "$class: the chain");
    }
};

subtest 'a role class without its creation method does not run by default' => sub {
    for my $class (qw(CtorApp CtorRunApp))
    {
        local @ARGV                       = qw(waits);
        local $CtorApp::Cmd::waits::COUNT = 0;
        my $app = eval { $class->new_with_cmd(%commands) };
        is($@,                          '',    "$class: no error") or next;
        is($CtorApp::Cmd::waits::COUNT, 0,     "$class: not run");
        is($app->execute_return,        undef, "$class: no return value");

        my $rv = test_cmd_ok($app, ['waits']);
        is_deeply($rv->execute_rv, ['waited'], "$class: the tester runs it");
    }
};

done_testing;
