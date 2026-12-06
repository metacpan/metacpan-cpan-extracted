use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Compiler ();

my $calls = 0;
my $compiler = ExtUtils::Configure::Compiler->new(runner => sub { $calls++; return (1, '') });

sub ask {
    my ($os, $where) = @_;
    $calls = 0;
    my $got = Fixture::probe(
        { name => 'p', code => 'x', os => $where, define => 'HAVE_P', absent => 'NO_P' },
        compiler => $compiler, os => $os,
    );
    return ($got->{answers}{p}, $got->{said}, $calls);
}

{
    my ($answer, $said, $called) = ask('MSWin32', '!MSWin32');
    ok(!$answer->{found}, 'not on this system: no');
    is($answer->{why}, 'os', 'why is os');
    is($said, '', 'nothing is printed');
    is($called, 0, 'the compiler is not called');
    is($answer->{define}, undef, 'and no name is set, found or absent');
}

is((ask('linux', '!MSWin32'))[2], 1, '!MSWin32 runs on linux');
is((ask('linux', 'linux'))[2], 1, 'linux runs on linux');
is((ask('darwin', 'linux'))[2], 0, 'linux does not run on darwin');
is((ask('freebsd', [ 'linux', 'freebsd' ]))[2], 1, 'a list runs on any of its names');
is((ask('darwin', [ 'linux', 'freebsd' ]))[2], 0, 'and on no other');
is((ask('cygwin', [ '!MSWin32', '!cygwin' ]))[2], 0, 'a list of nots runs on none of them');
is((ask('darwin', [ '!MSWin32', '!cygwin' ]))[2], 1, 'and on any other');
is((ask($^O, q{!} . $^O))[0]->{why}, 'os', 'not this very system');

done_testing;
