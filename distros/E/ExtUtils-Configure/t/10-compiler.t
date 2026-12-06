use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;

my $compiler = Fixture::compiler_or_skip();

my $good = "int euc_value(void) { return 0; }\nint main(void) { return euc_value(); }\n";
my $bad  = "int main(void) { return euc_no_such_name + ; }\n";

ok($compiler->compile('good', $good)->{ok}, 'a source that is C compiles');
{
    my $got = $compiler->compile('bad', $bad);
    ok(!$got->{ok}, 'a source that is not C does not');
    like($got->{output}, qr/error/i, "and the compiler's words come back");
}

ok($compiler->link('good', $good)->{ok}, 'it links');
ok(!$compiler->link('bad', $bad)->{ok}, 'the other does not');

ok($compiler->shared('good', $good)->{ok}, 'it links as a shared object');
ok(!$compiler->shared('bad', $bad)->{ok}, 'the other does not');

ok($compiler->run_program('good', $good)->{ok}, 'it runs and exits 0');
{
    my $got = $compiler->run_program('one', "int main(void) { return 3; }\n");
    ok(!$got->{ok}, 'a program that exits 3 is a failure');
    is($got->{status}, 3, 'and its status comes back');
}
{
    my $got = $compiler->run_program('says',
        "#include <stdio.h>\nint main(void) { puts(\"said this\"); return 0; }\n");
    like($got->{output}, qr/said this/, 'what a program writes comes back');
}

{
    my $kept = $compiler->link('kept', $good, keep => 1);
    ok(-e $kept->{program}, 'a program asked to be kept is kept');
    unlink $kept->{program};
}

opendir my $dh, $compiler->{dir} or die $!;
my @left = grep { !/\A\.\.?\z/ } readdir $dh;
closedir $dh;
is_deeply(\@left, [], 'nothing is left in the temporary directory');

is($compiler->cc, $Config::Config{cc} || 'cc', "the command is perl's own compiler");
ok(!$compiler->is_cl || $compiler->cc =~ /cl/i, 'is_cl is true only of cl');

done_testing;
