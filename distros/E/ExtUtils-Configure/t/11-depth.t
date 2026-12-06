use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;

my $compiler = Fixture::compiler_or_skip();

my $plain    = "int main(void) { return 0; }\n";
my $syntax   = "int main(void) { return + ; }\n";
my $unlinked = "int euc_defined_nowhere(void);\nint main(void) { return euc_defined_nowhere(); }\n";
my $fails    = "int main(void) { return 1; }\n";

sub found {
    my ($depth, $code) = @_;
    my $got = Fixture::probe({ name => 'p', code => $code, depth => $depth }, compiler => $compiler);
    return $got->{answers}{p};
}

ok(found(compile => $plain)->{found}, 'compile: yes');
ok(!found(compile => $syntax)->{found}, 'compile: no, for a syntax error');

ok(found(link => $plain)->{found}, 'link: yes');
ok(found(compile => $unlinked)->{found}, 'a function defined nowhere still compiles');
ok(!found(link => $unlinked)->{found}, 'link: no, for that function');

ok(found(run => $plain)->{found}, 'run: yes');
ok(found(link => $fails)->{found}, 'a program that returns 1 still links');
ok(!found(run => $fails)->{found}, 'run: no, for that program');

ok(found(shared => "int euc_f(void) { return 0; }\n")->{found}, 'shared: yes');
ok(!found(shared => $syntax)->{found}, 'shared: no');

{
    my $got = Fixture::probe({ name => 'p', code => $unlinked }, compiler => $compiler);
    ok(!$got->{answers}{p}{found}, 'the depth of a code probe is link where none is given');
    is($got->{answers}{p}{why}, 'failed', 'and why is failed');
}
is(found(link => $plain)->{why}, 'ok', 'why is ok for a yes');

done_testing;
