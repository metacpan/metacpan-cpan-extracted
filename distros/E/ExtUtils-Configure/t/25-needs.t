use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Compiler ();

Fixture::compiler_or_skip();
my $dir = Fixture::dist();
my $compiler = ExtUtils::Configure::Compiler->new(log => "$dir/log", fresh => 1);

my $bad   = "int main(void) { return euc_no_such_name; }\n";
my $good  = "int main(void) { return 0; }\n";
my $rung  = "#ifndef EUC_RUNG\n#error not this rung\n#endif\nint main(void) { return 0; }\n";

{
    my $got = Fixture::probe([
        { name => 'openssl', code => $bad },
        { name => 'ktls', code => $good, needs => 'openssl', define => 'HAVE_KTLS', absent => 'NO_KTLS' },
    ], compiler => $compiler);
    my $answer = $got->{answers}{ktls};
    ok(!$answer->{found}, 'a probe whose need answered no answers no');
    is($answer->{why}, 'needs', 'why is needs');
    is($answer->{define}, 'NO_KTLS', 'its absent name is set');
    like($got->{said}, qr/probe ktls \.+ no \(needs openssl\)/, 'the screen names the need');
    my @commands = Fixture::read_file("$dir/log") =~ /^command: /mg;
    is(scalar @commands, 1, 'and it is not run');
}

{
    my $got = Fixture::probe([
        { name => 'base', code => $rung, try => [ '', '-DEUC_RUNG' ] },
        { name => 'plain', code => $rung },
        { name => 'needy', code => $rung, needs => 'base' },
        { name => 'withy', code => $rung, with => 'base' },
    ], compiler => $compiler);
    ok($got->{answers}{base}{found}, 'the base passes on its second rung');
    ok(!$got->{answers}{plain}{found}, 'the same source alone does not');
    ok($got->{answers}{needy}{found}, "with needs it is built with the base's rung");
    ok($got->{answers}{withy}{found}, 'and with with');
    is($got->{answers}{needy}{cflags}, '', "the rung stays the base's and is not said twice");
}

{
    my $got = Fixture::probe([
        { name => 'base', code => $bad },
        { name => 'withy', code => $good, with => 'base' },
        { name => 'both', code => $good, needs => [ 'withy' ], with => [ 'base' ] },
    ], compiler => $compiler);
    ok($got->{answers}{withy}{found}, 'with a probe that answered no, it is still run');
    ok($got->{answers}{both}{found}, 'needs and with together');
}

{
    my $got = Fixture::probe([
        { name => 'a', code => $good },
        { name => 'b', code => $bad },
        { name => 'c', code => $good, needs => [ 'a', 'b' ] },
    ], compiler => $compiler);
    is($got->{answers}{c}{unmet}, 'b', 'of two needs, the one that answered no is named');
}

done_testing;
