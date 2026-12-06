use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

my $compiler = Fixture::compiler_or_skip();

sub ask {
    my (%probe) = @_;
    return Fixture::probe({ name => 'p', %probe }, compiler => $compiler)->{answers}{p};
}

{
    my $answer = ask(flag => '-O1');
    ok($answer->{found}, '-O1 is taken');
    is($answer->{flag}, '-O1', 'the answer holds the flag');
    is_deeply($answer->{to}, ['CCFLAGS'], 'and where it goes, CCFLAGS where nothing is said');
    is($answer->{cflags}, '', 'and it is not a cflag of the answer');
}
ok(!ask(flag => '-fno-such-flag-euc')->{found}, 'a made-up -f flag is not taken');

my ($status, $version) = $compiler->run($compiler->cc . ' --version');
SKIP: {
    skip 'not clang: gcc says nothing of a -Wno- flag it does not know', 1
        unless defined $version && $version =~ /clang/i;
    ok(!ask(flag => '-Wno-euc-no-such-warning')->{found},
        'a made-up -Wno- flag is not taken, which is what -Werror is there for');
}

my $dir = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'));
Fixture::in_dir($dir, sub {
    my (undef, $args) = Fixture::quietly(sub {
        ExtUtils::Configure::arguments(
            NAME   => 'Some::Dist',
            probes => [
                { name => 'a', flag => '-O1' },
                { name => 'b', flag => '-O1', to => 'OPTIMIZE' },
                { name => 'c', flag => '-O1', to => [ 'DEFINE', 'link' ] },
                { name => 'd', flag => '-fno-such-flag-euc', to => 'OPTIMIZE' },
            ],
        );
    });
    is($args->{CCFLAGS}, "$Config{ccflags} -O1", "CCFLAGS is perl's own and then the flag");
    is($args->{OPTIMIZE}, "$Config{optimize} -O1", "OPTIMIZE is perl's own and then the flag, and not the one refused");
    is($args->{DEFINE}, '-O1', 'DEFINE');
    is($args->{LDDLFLAGS}, "$Config{lddlflags} -O1", "the link line is perl's own and then the flag");

    (undef, $args) = Fixture::quietly(sub {
        ExtUtils::Configure::arguments(
            NAME     => 'Some::Dist',
            CCFLAGS  => '-DMINE',
            probes   => [ { name => 'a', flag => '-O1' } ],
        );
    });
    is($args->{CCFLAGS}, '-DMINE -O1', 'a CCFLAGS the file gave is kept and comes first');
    ok(!exists $args->{OPTIMIZE}, 'and a key no flag went to is not made');
});

done_testing;
