#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

use MooX::Cmd::Tester;

use FindBin qw($Bin);
use lib "$Bin/lib";

use FirstTestApp;
use SecondTestApp;
use ThirdTestApp;

{
    local @ARGV;
    my $cmd            = SecondTestApp->new_with_cmd(command_execute_method_name => "run");
    my $rv             = test_cmd_ok($cmd, []);
    my @execute_return = @{$rv->execute_rv};
    is_deeply(\@execute_return, [$cmd], 'Checking result of "SecondTestApp(command_base => "SecondTestApp::Cmd") => []"');
}

{
    local @ARGV;
    my $cmd            = SecondTestApp->new_with_cmd(command_base => "SecondTestApp::Cmd");
    my $rv             = test_cmd_ok($cmd, []);
    my @execute_return = @{$rv->execute_rv};
    is_deeply(\@execute_return, [$cmd], 'Checking result of "SecondTestApp(command_base => "SecondTestApp::Cmd") => []"');
}

{
    local @ARGV;
    my $cmd            = SecondTestApp->new_with_cmd(command_creation_chain_methods => "new");
    my $rv             = test_cmd_ok($cmd, []);
    my @execute_return = @{$rv->execute_rv};
    is_deeply(\@execute_return, [$cmd], 'Checking result of "SecondTestApp(command_creation_chain_methods => "new") => []"');
}

{
    local @ARGV;
    my $cmd = SecondTestApp->new_with_cmd(
        command_commands => {
            ifc => "SecondTestApp::Cmd::ifc",
            cwo => "SecondTestApp::Cmd::cwo"
        }
    );
    my $rv             = test_cmd_ok($cmd, []);
    my @execute_return = @{$rv->execute_rv};
    is_deeply(\@execute_return, [$cmd],
        'Checking result of "SecondTestApp(command_commands => {ifc => "SecondTestApp::Cmd::ifc", cwo => "SecondTestApp::Cmd::cwo"}) => []"'
    );
}

{
    local @ARGV;
    my $cmd = SecondTestApp->new_with_cmd(
        command_base                   => "SecondTestApp::Cmd",
        command_creation_chain_methods => "new"
    );
    my $rv             = test_cmd_ok($cmd, []);
    my @execute_return = @{$rv->execute_rv};
    is_deeply(\@execute_return, [$cmd], 'Checking result of "SecondTestApp(command_base => "SecondTestApp::Cmd") => []"');
}

{
    local @ARGV = qw(foo);
    my $cmd = ThirdTestApp->new_with_cmd(command_execute_from_new => undef);
    is($cmd->execute_return, undef, 'new_with_cmd did not run the command');
    my $rv = test_cmd_ok($cmd, [qw(foo)]);
    my ($self, undef, $chain) = @{$rv->execute_rv || []};
    is($self,  $cmd->command_chain_end, 'the plain command ran for "ThirdTestApp(command_execute_from_new => undef)"');
    is($chain, $cmd->command_chain,     'and got the chain');
}

{
    local @ARGV = qw(foo);
    my $cmd = ThirdTestApp->new_with_cmd(command_execute_from_new => 0);
    is($cmd->execute_return, undef, 'new_with_cmd did not run the command');
    my $rv = test_cmd_ok($cmd, [qw(foo)]);
    my ($self, undef, $chain) = @{$rv->execute_rv || []};
    is($self,  $cmd->command_chain_end, 'the plain command ran for "ThirdTestApp(command_execute_from_new => 0)"');
    is($chain, $cmd->command_chain,     'and got the chain');
}

{
    local @ARGV;
    my $cmd            = SecondTestApp->new_with_cmd(command_execute_return_method_name => "was_haste");
    my $rv             = test_cmd_ok($cmd, []);
    my @execute_return = @{$rv->execute_rv};
    is_deeply(\@execute_return, [$cmd],
        'Checking result of "SecondTestApp(command_execute_return_method_name => "was_haste") => []"');
}

{
    local @ARGV;
    eval { my $cmd = SecondTestApp->new_with_cmd(command_creation_chain_methods => "search_me"); };
    like(
        $@,
        qr/Can't find a creation method on/,
        'Load fails for SecondTestApp(command_creation_chain_methods => "search_me") => []'
    );
}

SKIP:
{
    # empty import list: main is no Moo class, MooX::Options cannot import here
    eval "use MooX::Options 4.100 (); 1" or skip("MooX::Options required 4.100 $@", 1);
    require OptionTestApp;
    local @ARGV = qw(oops);
    my $cmd = eval { OptionTestApp->new_with_cmd(command_creation_chain_methods => "new_with_options"); };
    like(
        $@,
        qr/Can't find a creation method on/,
        'Load fails for OptionTestApp(command_creation_chain_methods => "new_with_options") => []'
    );
}

done_testing;
