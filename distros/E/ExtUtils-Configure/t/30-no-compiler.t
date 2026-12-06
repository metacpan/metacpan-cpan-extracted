use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use Config;
use ExtUtils::Configure ();

plan skip_all => 'needs fork' unless $Config{d_fork};

my $xs = Fixture::dist(
    'lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'),
    'Dist.xs'          => "MODULE = Some::Dist  PACKAGE = Some::Dist\n",
);
my $pure = Fixture::dist('lib/Some/Dist.pm' => Fixture::module('Some::Dist', '0.01'));

sub without_compiler {
    my ($dir, @more) = @_;
    return Fixture::child($dir, sub {
        $ExtUtils::Configure::CONFIG = { %Config, cc => 'euc-no-such-compiler' };
        ExtUtils::Configure::WriteMakefile(NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm', @more);
    });
}

{
    my ($exit, $said) = without_compiler($xs);
    is($exit, 0, 'a dist with an .xs and no compiler exits 0');
    like($said, qr/^Some::Dist has C in it and no working C compiler was found \(euc-no-such-compiler\)\.$/m,
        'with the sentence, which names the dist and the compiler');
    like($said, qr/apt-get install build-essential.*xcode-select --install/s, 'and how one is installed');
    ok(!-e "$xs/Makefile", 'and no Makefile is written');
    like(Fixture::read_file("$xs/configure.log"), qr/^command: euc-no-such-compiler /m, 'the log has the command that was tried');
}

for my $key ([ C => ['a.c'] ], [ OBJECT => 'a$(OBJ_EXT)' ], [ XS => { 'a.xs' => 'a.c' } ]) {
    my ($exit) = without_compiler($pure, @$key);
    is($exit, 0, "a dist with $key->[0] given is one with C in it");
}

{
    $pure = Fixture::dist(q{lib/Some/Dist.pm} => Fixture::module(q{Some::Dist}, q{0.01}));
    my ($exit, $said) = without_compiler($pure);
    is($exit, 7, 'a pure-Perl dist carries on with no compiler');
    ok(-e "$pure/Makefile", 'and its Makefile is written');
    ok(!-e "$pure/configure.log", 'and no compiler was asked for');
}

SKIP: {
    require ExtUtils::Configure::Compiler;
    skip 'no working C compiler', 2 unless ExtUtils::Configure::Compiler->new->have_compiler;
    my ($exit) = Fixture::child($xs, sub {
        ExtUtils::Configure::arguments(NAME => 'Some::Dist', VERSION_FROM => 'lib/Some/Dist.pm');
    });
    is($exit, 7, 'the same dist with a compiler carries on');
    like(Fixture::read_file("$xs/configure.log"), qr/^status: 0$/m, 'and the log shows the empty program built');
}

done_testing;
