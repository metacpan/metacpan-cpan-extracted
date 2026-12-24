#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;

my @seen;    # [ class, @ARGV while constructing ], then what execute got

{

    package ArgsApp;
    use Moo;
    use MooX::Cmd;

    sub BUILD { push @seen, [@ARGV] }

    sub execute { push @seen, [@{$_[1]}] }

    package ArgsApp::Cmd::greet;
    use Moo;
    use MooX::Cmd;

    sub BUILD { push @seen, [@ARGV] }

    sub execute { push @seen, [@{$_[1]}] }
}

# the command lives in this file, so there is nothing to search for
my @commands = (
    command_base     => 'ArgsApp::Cmd',
    command_commands => {greet => 'ArgsApp::Cmd::greet'}
);

my @args = (
    '',          ' ',              '0',                 'two words',      ' padded ',    "tab\there",
    q{"double"}, q{'single'},      q{un"balanced},      q{it's},          'back\\slash', 'trailing\\',
    "new\nline", "trailing\n",     "\\\n",              '$HOME `x` *;|&', "caf\x{e9}",   "\x{263a} wide",
    "\x{1F999}", "\x{e9}\x{263a}", "carriage\r\nbreak", "nul\0byte",      "\x{a0}nbsp\x{a0}",
);

for my $arg (@args)
{
    my $name = join '', map { ord($_) > 32 && ord($_) < 127 ? $_ : sprintf '\x{%x}', ord } split //, $arg;

    local @ARGV = ($arg, 'greet', $arg, 'x', $arg);
    @seen = ();
    ArgsApp->new_with_cmd(@commands);
    is_deeply(\@seen, [[$arg], [$arg, 'x', $arg], [$arg, 'x', $arg]], "around the command word: '$name'");

    local @ARGV = ($arg);
    @seen = ();
    ArgsApp->new_with_cmd(@commands);
    is_deeply(\@seen, [[$arg], [$arg]], "without a command word: '$name'");
}

done_testing;
