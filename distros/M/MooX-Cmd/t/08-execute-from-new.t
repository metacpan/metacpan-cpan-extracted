#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use MooX::Cmd::Tester;    # before the application, to catch its exit

use FindBin qw($Bin);
use lib "$Bin/lib";

use NoExecApp;

my @cases = (
    ['command class', [qw(x hallo)], [], [qw(NoExecApp NoExecApp::Cmd::x)]],
    [
        'nested command class', [qw(outer inner hallo)],
        [],                     [qw(NoExecApp NoExecApp::Cmd::outer NoExecApp::Cmd::outer::Cmd::inner)]
    ],
    ['plain class', [qw(plain hallo)], [command_execute_from_new => 0], [qw(NoExecApp NoExecApp::Cmd::plain)]],
    [
        'plain class below a command class', [qw(noexec plain hallo)],
        [],                                  [qw(NoExecApp NoExecApp::Cmd::noexec NoExecApp::Cmd::noexec::Cmd::plain)]
    ],
);

for my $case (@cases)
{
    my ($name, $argv, $params, $chain) = @$case;

    subtest $name => sub {
        local @ARGV = @$argv;
        local @NoExecApp::EXECUTED;

        my $app = eval { NoExecApp->new_with_cmd(@$params) };
        is($@, '', 'new_with_cmd does not die');
        isa_ok($app, 'NoExecApp') or return;
        is_deeply(\@NoExecApp::EXECUTED,                [],        'nothing is executed');
        is_deeply([map { ref } @{$app->command_chain}], $chain,    'the chain is complete');
        is_deeply([@ARGV],                              ['hallo'], '@ARGV holds the arguments of the command');

        is($app->execute_return, undef, 'execute_return stays undef');

        is($app->command_chain_end->execute(\@ARGV, $app->command_chain), 'ran', 'command_chain_end->execute works');
        is_deeply(\@NoExecApp::EXECUTED, [$chain->[-1]], 'only the deepest command ran');
    };
}

subtest 'the tester runs a command which did not run itself' => sub {
    local @NoExecApp::EXECUTED;

    my $rv = test_cmd_ok(NoExecApp => [qw(echo hallo welt)]);
    is($rv->error, undef, 'no error');
    is_deeply($rv->execute_rv, [qw(hallo welt NoExecApp NoExecApp::Cmd::echo)], 'execute got args and chain');
};

subtest 'the tester runs a plain command class which did not run itself' => sub {
    local @NoExecApp::EXECUTED;

    my $rv = test_cmd_ok(NoExecApp => [qw(noexec plain hallo)]);
    is($rv->error, undef, 'no error');
    is_deeply(\@NoExecApp::EXECUTED, ['NoExecApp::Cmd::noexec::Cmd::plain'], 'only the plain command ran');
    is_deeply($rv->execute_rv,       ['ran'],                                'its return value');
};

subtest 'the tester does not run a plain command class twice' => sub {
    for my $argv ([qw(plain hallo)], [qw(plain)])
    {
        local @NoExecApp::EXECUTED;

        my $rv = test_cmd_ok(NoExecApp => $argv);
        is_deeply(\@NoExecApp::EXECUTED, ['NoExecApp::Cmd::plain'], 'ran once, from new_with_cmd');
        is_deeply($rv->execute_rv,       ['ran'],                   'its return value');
    }

    local @NoExecApp::EXECUTED;
    local @ARGV = qw(plain);
    my $app = NoExecApp->new_with_cmd(command_execute_return_method_name => 'was_haste');
    @NoExecApp::EXECUTED = ();
    test_cmd_ok($app, [qw(plain)]);
    is_deeply(\@NoExecApp::EXECUTED, [], 'a renamed return value does not run it again');
};

subtest 'the tester reports a plain command which dies' => sub {
    no warnings qw(redefine once);
    local *NoExecApp::Cmd::noexec::Cmd::plain::execute = sub { die "boom\n" };

    my $rv = test_cmd(NoExecApp => [qw(noexec plain)]);
    is($rv->error, "boom\n", 'the error is returned');
    isnt($rv->exit_code, 0, 'no success');
};

done_testing;
