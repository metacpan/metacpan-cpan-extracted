use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Compiler ();

Fixture::compiler_or_skip();

my $dir = Fixture::dist();
my $log = "$dir/the.log";
Fixture::write_file($log, "from an earlier run\n");
my $compiler = ExtUtils::Configure::Compiler->new(log => $log, fresh => 1);

Fixture::probe(
    [
        { name => 'broken', code => "int main(void) { return euc_no_such_name; }\n" },
        { name => 'works', code => "int main(void) { return 0; }\n", depth => 'run' },
    ],
    compiler => $compiler,
);

my $text = Fixture::read_file($log);
unlike($text, qr/from an earlier run/, 'the log is made new');
like($text, qr/^== probe broken ==$/m, "the probe's name");
like($text, qr/^source .*broken.*:\nint main\(void\) \{ return euc_no_such_name; \}$/m, 'its source');
like($text, qr/^command: \Q@{[ $compiler->cc ]}\E .*broken/m, 'the command as it was run');
like($text, qr/euc_no_such_name.*\n(?:.*\n)*?status: [1-9]/, "the compiler's words, then a status that is not 0");
like($text, qr/^answer: no \(failed\)$/m, 'the answer and why');
like($text, qr/^== probe works ==$/m, 'the second probe');
like($text, qr/^status: 0\nanswer: yes \(ok\)$/m, 'its status and answer');
my @commands = $text =~ /^command: /mg;
is(scalar @commands, 3, 'three commands: a link, a link and a run');

{
    my $quiet = ExtUtils::Configure::Compiler->new;
    ok(eval { $quiet->note('nothing'); 1 }, 'a compiler with no log takes a note and drops it');
}

done_testing;
