use strict;
use warnings;
use Test::More;
use ExtUtils::Configure ();

sub args { return ExtUtils::Configure::arguments(NAME => 'Game::Poker', @_) }

for my $glob ('Game-Poker-*', 'Game-Poker*', 'Game-*', '*.tar.gz', '*') {
    my $ok = eval { args(clean => { FILES => "Poker.c $glob" }); 1 };
    ok(!$ok, "'$glob' is refused");
    like($@, qr/\Q$glob\E.*Game-Poker-<version>\.tar\.gz/, 'and the sentence says what it would delete');
}

{
    my $ok = eval { args(DISTNAME => 'Other-Name', clean => { FILES => 'Other-Name-*' }); 1 };
    ok(!$ok, 'the glob is read against DISTNAME where one is given');
}

{
    my $got = args(clean => { FILES => 'Install src/*$(OBJ_EXT) Poker.c' });
    is($got->{clean}{FILES}, 'Install src/*$(OBJ_EXT) Poker.c', 'plain names and other globs pass');
}

{
    my $got = args(clean => { FILES => [ 'one', 'two', 'one' ] });
    is($got->{clean}{FILES}, 'one two', 'a list is taken, each name once');
}

ok(!exists args()->{clean}, 'nothing to clean, no clean key');

done_testing;
