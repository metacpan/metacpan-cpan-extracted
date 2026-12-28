use v5.38;
use Test2::V0;

use lib 't/lib';
use Project qw(mutate statuses);
use File::Temp ();

# The statuses of the mutants of one module, with one test
my sub mutants ($module, $test) {
    return statuses(mutate('lib/My.pm' => "package My; use v5.38;\n$module\n1;\n", 't/my.t' => "use v5.38; use Test2::V0;\n$test\ndone_testing;\n"));
}

subtest 'mutants that do not end' => sub {
    is mutants('sub f ($n) { my $i = 0; until ($i == $n) { $i += 1 } return $i }', 'use My; is My::f(3), 3;'), [
        '2:24 until -> never until killed',
        '2:34 == -> != killed',
        '2:46 += -> -= timeout',
    ], 'an infinite loop';
    is mutants('sub f ($wait) { if ($wait) { exec "sleep", 60 } return 1 }', 'use My; is My::f(0), 1;'), ['2:16 if -> unless timeout'], 'another program';
    is mutants('sub f ($wait) { if ($wait) { fork or sleep 2; exit 1 } return 1 }', 'use My; is My::f(0), 1;'), [ '2:16 if -> unless killed', '2:34 or -> and not reached' ],
       'it ends, but a process that it has started does not';
    is mutants('sub f ($wait) { if ($wait) { sleep 60 } return 1 }', 'use My; is My::f(0), 1;'), ['2:16 if -> unless timeout'], 'a long sleep';
};

subtest 'how a test ends' => sub {
    my $module = 'sub f ($n) { exit 0 if $n; return 1 }';
    is mutants($module, 'use My; ok My::f(0); ok 1;'), ['2:20 if -> unless killed'], 'too early, with a success';
    is mutants($module, 'plan 1; use My; ok My::f(0);'), ['2:20 if -> unless killed'], 'too early, with a plan';
    is mutants($module, 'use My; subtest a => sub { ok My::f(0) }; ok 1;'), ['2:20 if -> unless killed'], 'too early, in a subtest';
    is mutants($module, 'use My; subtest a => sub { ok 1 }; ok My::f(0); ok 1;'), ['2:20 if -> unless killed'], 'too early, after a subtest';
    is statuses(mutate('lib/My.pm' => "package My; use v5.38;\n$module\n1;\n", 't/my.t' => <<'PERL')), ['2:20 if -> unless killed'], 'too early, in one of Test::More';
use Test::More;
use My;
ok 1;
subtest a => sub { is_deeply [My::f(0)], [1] };
done_testing;
PERL
    is mutants('sub f ($n) { return $n + 1 }', 'use My; ok 1; My::f(1);'), ['2:23 + -> - survived'], 'nothing was checked';
    is mutants('sub f ($n) { die "no" if $n; return 1 }', 'use My; ok 1; My::f(0);'), ['2:22 if -> unless killed'], 'with an exception';
    is mutants('sub f ($n) { return $n + 1 }', 'use My; todo "later" => sub { is My::f(1), 2 };'), ['2:23 + -> - survived'], 'a failure that is expected';
    is mutants('sub f ($n) { return $n + 1 }', 'use My; subtest a => sub { subtest b => sub { is My::f(1), 2 } };'), ['2:23 + -> - killed'], 'in a subtest';
    is mutants('sub f ($n) { return $n + 1 }', 'use My; is intercept { is My::f(1), 2 }->state->{failed}, 0;'), ['2:23 + -> - killed'], 'in what is intercepted';
    is mutants('sub f ($n) { return $n + 1 }', 'use My; intercept { is My::f(1), 2 }; ok 1;'), ['2:23 + -> - survived'], 'intercepted for nothing';
    is mutants('sub f ($n) { return $n + 1 }', 'use My; intercept { subtest a => sub { is My::f(1), 2 } }; ok 1;'), ['2:23 + -> - survived'], 'also in a subtest';
};

subtest 'other processes and mutants' => sub {
    is mutants('sub f ($wait) { if ($wait) { exec $^X, "-e1" } return 1 }', 'use My; is My::f(0), 1;'), ['2:16 if -> unless killed'], 'another program ends well';
    is mutants('sub f ($n) { return $n + 1 }', <<'PERL'), ['2:23 + -> - survived'], 'a process of the mutant ends early';
use My;
My::f(1);
my $pid = fork // die;
exit 0 if !$pid;
waitpid $pid, 0;
is $?, 0;
PERL
    is mutants('sub f ($n) { return $n + 1 }', <<'PERL'), ['2:23 + -> - not tried'], 'while the test has a process';
use My;
my $pid = fork // die;
if (!$pid) { sleep 1; require POSIX; POSIX::_exit(0) }
My::f(1);
is waitpid($pid, 0), $pid;
PERL
    is mutants('sub f ($n) { return $n + 1 }', <<'PERL'), ['2:23 + -> - killed'], 'and once it has ended';
use My;
my $pid = fork // die;
if (!$pid) { require POSIX; POSIX::_exit(0) }
My::f(1);
is waitpid($pid, 0), $pid;
is My::f(1), 2;
PERL
    is mutants('sub f ($n) { return $n + 1 }', <<'PERL'), ['2:23 + -> - not tried'], 'a module that only another process loads';
my $pid = fork // die;
if (!$pid) { require My; require POSIX; POSIX::_exit(My::f(2)) }
waitpid $pid, 0;
is $? >> 8, 3;
PERL

    my $marker         = File::Temp->new;
    local $ENV{MARKER} = $marker->filename;
    is mutants('sub f ($wait) { if ($wait) { system $^X, "-e", q{sleep 2; open my $out, ">>", shift; print $out "late"}, $ENV{MARKER} } return 1 }',
        'use My; is My::f(0), 1;'), ['2:16 if -> unless timeout'], 'a program that the mutant waits for';
    sleep 2;
    is -s $marker->filename, 0, 'it is stopped too';
};

subtest 'alarms and callbacks' => sub {
    is mutants('sub f ($n) { return $n + 1 }', <<'PERL'), ['2:23 + -> - survived'], 'an alarm that the test waits for';
use My;
my $count = 0;
local $SIG{ALRM} = sub { $count++ };
Time::HiRes::ualarm(100_000);
My::f(1);
select undef, undef, undef, 0.2;
is $count, 1;
use Time::HiRes ();
PERL
    is mutants('sub f ($wait) { if ($wait) { sleep 60 } return 1 }', <<'PERL'), ['2:16 if -> unless timeout'], 'one that is for the test';
use My;
alarm 30;
is My::f(0), 1;
alarm 0;
PERL
    # Test2 only looks after the end of the process that has made the first assertion
    for my $first ('', "ok 1, 'the first';") {
        my $when = $first ? 'after an assertion' : 'before any assertion';
        my $test = sub ($callback, $more = '') {
            return <<~PERL;
                use My;
                use Test2::API qw(test2_add_callback_exit test2_stack);
                $first
                my \$got   = My::f(1);
                my \$calls = 0;
                test2_add_callback_exit(sub (\$context, \$real, \$new) { $callback });
                $more
                ok 1;
                PERL
        };
        my $module = 'sub f ($n) { return $n + 1 }';
        is mutants($module, $test->('$$new = 3 if $got != 2')), ['2:23 + -> - killed'], "a callback that fails, $when";
        is mutants($module, $test->('')), ['2:23 + -> - survived'], "one that does not, $when";
        is mutants($module, $test->('$$new = 3 if $calls++')), ['2:23 + -> - survived'], "it is called once, $when";
        is mutants($module, $test->('$$new = 3 if $got != 2', 'test2_stack->top->set_no_ending(1);')), ['2:23 + -> - survived'],
           "it is not called without an ending, $when";
    }
};

# Test2 looks in many places whether it is still in the same process
subtest 'where the test is when a mutant starts' => sub {
    my $module = 'sub f ($n) { return $n + 1 }';
    my %body   = (survived => 'ok My::f(1) < 5;', killed => 'is My::f(1), 2;');
    for my $status (sort keys %body) {
        my $check = $body{$status} =~ s/ok (.*);/ok($1);/r;
        my %test  = (
            'a subtest of Test2'      => "use My; subtest one => sub { subtest two => sub { $check }; ok 1 }; ok 1;",
            'a streamed subtest'      => "use My; use Test2::Tools::Subtest qw(subtest_streamed); subtest_streamed one => sub { $check }; ok 1;",
            'one that cannot fork'    => "use My; use Test2::API qw(run_subtest); run_subtest('one', sub { $check }, { no_fork => 1 }); ok 1;",
            'intercept'               => "use My; my \$events = intercept { $check }; is \$events->state->{failed}, 0; ok 1;",
            'describe and it'         => "use My; use Test2::Tools::Spec; describe one => sub { before_each b => sub { My::f(1) }; it two => sub { $check }; it three => sub { ok 1 } };",
            'an asynchronous subtest' => "use My; use Test2::Tools::AsyncSubtest; my \$one = async_subtest('one'); \$one->run(sub { $check }); \$one->finish; ok 1;",
            'Test2::IPC'              => "use Test2::IPC; use My; subtest one => sub { $check }; ok 1;",
            'todo'                    => "use My; my \$todo = todo 'later'; ok 0; undef \$todo; subtest one => sub { $check };",
        );
        is mutants($module, $test{$_}), ["2:23 + -> - $status"], "$status in $_" for sort keys %test;

        my $more = sub ($code) { statuses(mutate('lib/My.pm' => "package My; use v5.38;\n$module\n1;\n", 't/my.t' => "use v5.38; use Test::More; use My;\n$code\ndone_testing;\n")) };
        is $more->("subtest one => sub { subtest two => sub { $check }; ok 1 }; ok 1;"), ["2:23 + -> - $status"], "$status in a subtest of Test::More";
        is $more->("subtest one => sub { plan tests => 1; $check }; ok 1;"), ["2:23 + -> - $status"], "$status in one with a plan";
        is $more->("$check ok 1;"), ["2:23 + -> - $status"], "$status outside of any";
    }
    is mutants($module, <<'PERL'), ['2:23 + -> - survived'], 'the test sees the real number';
use My;
my $before = $$;
My::f(1);
require POSIX;
is $$, POSIX::getpid();
my $count = 0;
local $SIG{USR1} = sub { $count++ };
kill USR1 => $$;
is $count, 1;
PERL
    is statuses(mutate('lib/My.pm' => "package My; use v5.38;\n$module\n1;\n", 't/my.t' => <<'PERL')), ['2:23 + -> - survived'], 'also with Test::More';
use v5.38;
use Test::More;
use My;
use POSIX ();
My::f(1);
is $$, POSIX::getpid();
is_deeply [$$], [POSIX::getpid()];
subtest one => sub { cmp_ok $$, '==', POSIX::getpid() };
{
    package Test2::APIClient;
    sub number { return $$ }
}
is Test2::APIClient::number(), POSIX::getpid();
done_testing;
PERL
    is mutants($module, <<'PERL'), ['2:23 + -> - survived'], 'the parent keeps its temporary files';
use My;
use File::Temp;
my ($handle, $path) = File::Temp::tempfile(UNLINK => 1);
{ my $directory = File::Temp->newdir; My::f(1); ok -d $directory; }
ok -f $path;
PERL
};

subtest 'when the module is loaded' => sub {
    my $module = 'sub f ($n) { return $n + 1 }';
    is mutants($module, 'require "./lib/My.pm"; is My::f(1), 2;'), ['2:23 + -> - killed'], 'by its path';
    is mutants($module, 'ok 1; subtest late => sub { require My; is My::f(1), 2 };'), ['2:23 + -> - killed'], 'while the test runs';
    is mutants($module, 'is [require My], [1]; is [require My], [1]; is My::f(1), 2;'), ['2:23 + -> - killed'], 'and what "require" returns'
            if $] >= 5.040;    # Perl 5.38 returns what a hook returns, too
    is mutants($module, 'eval q{use My; 1} or die; is My::f(1), 2;'), ['2:23 + -> - killed'], 'in a string eval';
    is mutants("$module\nour \$three = f(2);", 'use My; is $My::three, 3;'), ['2:23 + -> - not reached'], 'what only runs meanwhile is not changed';
    is mutants("no warnings 'redefine'; $module", 'use My; is My::f(1), 2; delete $INC{"My.pm"}; require My; My::f(1);'), ['2:47 + -> - killed'], 'twice';
    is mutants("BEGIN { my \$n = 1; die if \$n + 1 == 3 }\n$module", 'use My; is My::f(1), 2;'), ['3:23 + -> - killed'], 'nor is a BEGIN block';
    is mutants("$module\nour \$n = 3 * f(1);", 'use My; is My::f(1), 2;'), ['2:23 + -> - killed'], 'nor the code outside of any sub';
    is mutants("$module\nno warnings; eval 'sub f { 2 }';", 'use My; is My::f(1), 2;'), ['2:23 + -> - not reached'], 'a sub that is replaced';
};

subtest 'what the test shares with the mutants' => sub {
    my $module = 'sub f ($n) { return $n + 1 }';
    is mutants($module, <<'PERL'), ['2:23 + -> - survived'], 'the place in a file';
use My;
use Fcntl qw(F_DUPFD);
open my $in, '<', $0 or die;
open my $far, '<&=', fcntl($in, F_DUPFD, 200) or die;
sysread $in, my $first, 10;
My::f(1);
sysread $far, my $others, 1e6;
is length $others, (-s $0) - 10, 'the rest';
PERL
    is mutants($module, <<'PERL'), ['2:23 + -> - survived'], 'the signals';
use My;
my $count = 0;
local $SIG{CHLD} = sub { $count++ };
My::f(1);
select undef, undef, undef, 0.05;
is $count, 0;
local $SIG{CHLD} = 'IGNORE';
is wait, -1;
PERL
    is mutants($module, <<'PERL'), ['2:23 + -> - not tried'], 'code that only runs in another process';
use My;
my $pid = fork // die;
if (!$pid) { require POSIX; POSIX::_exit(My::f(2)) }
waitpid $pid, 0;
is $? >> 8, 3;
PERL
    is mutants($module, <<'PERL'), ['2:23 + -> - survived'], 'the temporary files';
use My;
use File::Temp;
my $directory = File::Temp->newdir;
{ open my $out, '>', "$directory/file" or die; print $out 'text'; }
my $buffered = File::Temp->new;
print $buffered "one\n";
My::f(1);
print $buffered "two\n";
close $buffered;
ok -s "$directory/file";
is -s $buffered->filename, 8;
PERL
    is mutants($module, <<'PERL'), ['2:23 + -> - survived'], 'what the test does with the output';
use My;
use Test::More ();
ok 1;
open my $kept, '>&', \*STDOUT or die;
open STDOUT, '>', 'output' or die;
my $n = My::f(1);
system $^X, '-e', 'print "from a program"';
print "text\n";
open STDOUT, '>&', $kept or die;
open my $in, '<', 'output' or die;
is scalar(<$in>), "from a programtext\n";
ok defined(Test::More->builder->output);
PERL
    is mutants($module, 'use My; $! = 2; $@ = "kept"; my $n = My::f(1); is 0 + $!, 2; is $@, "kept";'), ['2:23 + -> - survived'], 'the errors';
};

subtest 'operands that are no numbers or strings' => sub {
    is mutants('sub f ($x) { my $n = 0; while ($x) { $n++ } return $n }', <<'PERL'), ['2:24 while -> never while killed'], 'an object that is true three times';
use My;
{ package Countdown; use overload bool => sub ($self, @) { $$self-- > 0 }; }
is My::f(bless \(my $left = 3), 'Countdown'), 3;
PERL
    is mutants('sub f ($x, $y) { return $x == $y }', <<'PERL'), ['2:27 == -> != killed'], 'objects';
use My;
my $count = 0;
{ package Number; use overload '==' => sub { $count++; 1 }, '!=' => sub { $count++; 0 }; }
ok My::f(bless([], 'Number'), 1);
is $count, 1, 'compared only once';
PERL
    is mutants('no warnings; sub f ($x) { return $x < 1 }', 'use My; ok My::f(undef);'), [ '2:36 < -> <= survived', '2:36 < -> >= killed' ], 'undef';
    is mutants('sub f ($x) { return $x < 1 }', 'use My; like warning { My::f("a") }, qr/numeric/; '), [ '2:23 < -> <= survived', '2:23 < -> >= survived' ], 'one warning, not three';
};

subtest 'other modules of the same name' => sub {
    my $result = mutate(
        'lib/My.pm'   => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\n1;\n",
        't/lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n * 2 }\n1;\n",
        't/mock.t'    => "use lib 't/lib'; use Test2::V0; use My; is My::f(1), 2; done_testing;\n",
    );
    is statuses($result), [], 'the mock is not changed';
    is $result->{unused}, ['lib/My.pm'], 'and the real one is not loaded';
};

subtest 'two files of the same name' => sub {
    my $result = mutate(
        'lib/My.pm'   => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\n1;\n",
        't/lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n * 2 }\n1;\n",
        't/my.t'      => "use Test2::V0; use My; is My::f(1), 2; done_testing;\n",
        { include => [ 'lib', 't/lib' ], files => [ 'lib/My.pm', 't/lib/My.pm' ] },
    );
    is statuses($result), ['2:23 + -> - killed'], 'the one that is loaded';
    is $result->{unused}, ['t/lib/My.pm'], 'and the other one';
};

subtest 'a mutant that spoils the test' => sub {
    my $result = mutate(
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\n1;\n",
        't/my.t'    => "use Test2::V0; use My;\nopen my \$out, '>', 'file' or die; close \$out;\nMy::f(1);\nok -f 'file';\nunlink 'file';\ndone_testing;\n",
    );
    is [ map { "$_->{test}: $_->{reason}" } $result->{broken}->@* ], ['t/my.t: it fails when Test2::Mutation watches it'], 'it is not used';
    is $result->{mutants}, [], 'and says nothing about the mutants';
    is $result->{unused}, [], 'but it has loaded the file';
};

subtest 'several files' => sub {
    my $result = mutate(
        'lib/First.pm'  => "package First; use v5.38; use Second;\nsub f (\$n) { return \$n > 1 && Second::g(\$n) }\n1;\n",
        'lib/Second.pm' => "package Second; use v5.38;\nsub g (\$n) { return \$n * 2 }\n1;\n",
        't/a.t'         => "use v5.38; use Test2::V0; use First; is First::f(2), 4;\ndone_testing;\n",
        't/b.t'         => "use v5.38; use Test::More; use First; ok !First::f(1);\ndone_testing;\n",
        't/c.t'         => "use Test2::V0; skip_all 'not today';\n",
        't/broken.t'    => "use Test2::V0; ok 0, 'always'; done_testing;\n",
        't/output.t'    => "use lib 'lib'; use Test2::API (); use First; print \"1..1\\nok 1\\n\";\n",
        't/plain.t'     => "use lib 'lib'; use First; print \"1..1\\nok 1\\n\";\n",
    );
    is [ map { "$_->{path}:$_->{line} $_->{text} -> $_->{replacement} $_->{status}" } $result->{mutants}->@* ], [
        'lib/First.pm:2 > -> >= killed',
        'lib/First.pm:2 > -> <= killed',
        'lib/First.pm:2 && -> || killed',
        'lib/Second.pm:2 * -> / killed',
    ], 'one test is enough to notice';
    is [ map { $_->{test} } $result->{mutants}->@[ 0, 3 ] ], [ 't/b.t', 't/a.t' ], 'the test that does';
    is [ map { "$_->{test}: $_->{reason}" } $result->{broken}->@* ], [
        't/broken.t: it fails without any mutation',
        't/output.t: it does not use Test2 or Test::More, so its failures cannot be seen',
        't/plain.t: it does not use Test2 or Test::More, so its failures cannot be seen',
    ], 'the tests that cannot be used';
    like $result->{broken}[0]{output}, qr/not ok 1 - always/, 'with their output';
};

subtest 'a caller that changes how files are read and written' => sub {
    my @files = ('lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n >= 1 }\n1;\n", 't/my.t' => "use Test2::V0;\nuse My;\nok My::f(1);\ndone_testing;\n");
    for my $exact (0, 1) {
        my $expected = statuses(mutate(@files, { exact => $exact }));
        ok scalar(grep { /killed/ } @$expected), 'a mutant is noticed';
        local ($,, $\, $/) = ('-', "\n", undef);    # $\ is the one of perl -l
        is statuses(mutate(@files, { exact => $exact })), $expected, "the same as without, exact: $exact";
    }
};

subtest 'unusual names' => sub {
    my @files    = ('lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n >= 1 }\n1;\n");
    my $test     = "use Test2::V0; use My; ok My::f(1); done_testing;\n";
    my $expected = [ '2:23 >= -> > killed', '2:23 >= -> < killed' ];
    is statuses(mutate(@files, '-e die.t' => $test, { tests => ['-e die.t'] })), $expected, 'a test that looks like an option';

    my $directory      = File::Temp->newdir;
    local $ENV{TMPDIR} = "$directory/one, two";
    mkdir $ENV{TMPDIR} or die $!;
    is statuses(mutate(@files, 't/my.t' => $test)), $expected, 'a directory for temporary files with a comma';

    like dies { mutate(@files, "lib/My\nx\ty.pm" => "1;\n", 't/my.t' => $test) }, qr/a tab or a line end/, 'a module with a line end and a tab';
};

done_testing;
