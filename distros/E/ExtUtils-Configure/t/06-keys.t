use strict;
use warnings;
use Test::More;
use ExtUtils::Configure ();

sub args { return ExtUtils::Configure::arguments(NAME => 'Some::Dist', @_) }

ok(!eval { args(sorces => ['a']); 1 }, 'an unknown lower-case key dies');
like($@, qr/'sorces' is not a key/, 'and the sentence names it');

for my $key (qw(macro depend clean realclean dist test dynamic_lib)) {
    my $got = eval { args($key => { X => 'y' }) };
    ok($got, "MakeMaker's '$key' passes") or diag $@;
    ok(exists $got->{$key}, 'and is handed on');
}

{
    my $got = args(postamble => { X => 'y' });
    is_deeply($got->{postamble}, { X => 'y' }, "a postamble hash is MakeMaker's and is handed on");
}

for my $key (sort keys %ExtUtils::Configure::OWN) {
    my $got = eval { args($key => []) };
    ok($got, "the module's '$key' passes") or diag $@;
    ok(!exists $got->{$key}, 'and MakeMaker is not handed it');
}

{
    my $got = args(Some_Upper => 1, INC => '-Iinclude');
    is($got->{INC}, '-Iinclude', 'a key in capitals passes through');
    ok(exists $got->{Some_Upper}, 'known to MakeMaker or not');
}

ok(!eval { ExtUtils::Configure::arguments(VERSION_FROM => 'x'); 1 }, 'no NAME dies');

done_testing;
