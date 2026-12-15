#!/usr/bin/perl

# A clone of %ENV, %SIG or a special variable is plain data: writing to
# it must not change the process environment, the signal handlers or
# the special variable it was copied from.

use strict;
use warnings;
use Test::More;
use Clone qw(clone);
use B;

sub magic_types {
    my ($ref) = @_;
    my $obj = B::svref_2object($ref);
    return '' unless $obj->isa('B::PVMG');
    my $types = '';
    for (my $mg = $obj->MAGIC; $mg; $mg = $mg->MOREMAGIC) {
        $types .= $mg->TYPE;
    }
    return $types;
}

# Exit status of a child perl: 0 when $ENV{$name} is absent, 1 when set
# to $want, 2 when set to anything else.
sub child_env_state {
    my ($name, $want) = @_;
    my $code = 'my $v = $ENV{' . $name . '}; exit(!defined $v ? 0 : $v eq $ARGV[0] ? 1 : 2)';
    system($^X, '-e', $code, defined $want ? $want : '');
    return $? >> 8;
}

# %ENV
{
    $ENV{CLONE_T_KEEP} = 'original';
    delete $ENV{CLONE_T_NEW};

    my $env = clone(\%ENV);
    is_deeply($env, {%ENV}, '%ENV clone holds the same pairs');
    is(magic_types($env), '', '%ENV clone carries no env magic');
    is(magic_types(\$env->{CLONE_T_KEEP}), '', '%ENV clone element carries no envelem magic');

    $env->{CLONE_T_NEW} = 'from-clone';
    ok(!exists $ENV{CLONE_T_NEW}, 'store in the clone: %ENV unchanged');
    is(child_env_state('CLONE_T_NEW'), 0, 'store in the clone: a child process does not see it');

    $env->{CLONE_T_KEEP} = 'changed';
    is($ENV{CLONE_T_KEEP}, 'original', 'update in the clone: %ENV unchanged');
    is(child_env_state('CLONE_T_KEEP', 'original'), 1, 'update in the clone: a child sees the original');

    delete $env->{CLONE_T_KEEP};
    is($ENV{CLONE_T_KEEP}, 'original', 'delete in the clone: %ENV unchanged');
    is(child_env_state('CLONE_T_KEEP', 'original'), 1, 'delete in the clone: a child still sees it');

    %$env = ();
    is($ENV{CLONE_T_KEEP}, 'original', 'clearing the clone leaves %ENV alone');
    is(child_env_state('CLONE_T_KEEP', 'original'), 1, 'clearing the clone: a child still sees it');

    my $nested = clone({ env => \%ENV });
    $nested->{env}{CLONE_T_NEW} = 'nested';
    is(child_env_state('CLONE_T_NEW'), 0, 'nested %ENV clone: a child does not see a store');

    $ENV{CLONE_T_NEW} = 'real';
    is(child_env_state('CLONE_T_NEW', 'real'), 1, 'the real %ENV still reaches a child');
    delete $ENV{CLONE_T_NEW};
    delete $ENV{CLONE_T_KEEP};
}

# %SIG
SKIP: {
    skip 'no SIGUSR1 on this platform', 4
        unless exists $SIG{USR1} && $^O ne 'MSWin32';

    local $SIG{USR1} = 'IGNORE';
    my $sig = clone(\%SIG);
    is(magic_types($sig), '', '%SIG clone carries no sig magic');

    my $fired = 0;
    $sig->{USR1} = sub { $fired++ };
    is($SIG{USR1}, 'IGNORE', 'store in the %SIG clone: $SIG{USR1} unchanged');
    kill USR1 => $$;
    sleep 0;
    is($fired, 0, 'store in the %SIG clone: no handler installed');
    is(ref $sig->{USR1}, 'CODE', 'the %SIG clone keeps the stored value');
}

# Special variables
{
    my $name = $0;
    my $c = clone(\$0);
    is($$c, $name, 'clone of $0 holds its value');
    is(magic_types($c), '', 'clone of $0 carries no special-variable magic');
    $$c = 'clone-t-changed';
    is($0, $name, 'sanity: $0 unchanged after a store in its clone');

    "abc" =~ /(b)/;
    my $one = clone(\$1);
    "xyz" =~ /(z)/;
    is($$one, 'b', 'clone of $1 is a snapshot, not the current match');

    my $rs = clone(\$/);
    is($$rs, $/, 'clone of $/ holds its value');
    is(magic_types($rs), '', 'clone of $/ carries no special-variable magic');
}

done_testing;
