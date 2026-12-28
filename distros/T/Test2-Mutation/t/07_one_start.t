# Perl starts once for a quick test: the first mutant starts in the middle of the run that records
use v5.38;
use Test2::V0;

use lib 't/lib';
use Project qw(mutate statuses);
use File::Temp ();
use Test2::Mutation::Pool;

my $starts = 0;
{
    no warnings 'redefine';
    my $start = \&Test2::Mutation::Pool::_start;
    *Test2::Mutation::Pool::_start = sub { $starts++; $start->(@_) };
}

# How often perl has started, and the statuses
my sub run_files (@files) {
    $starts = 0;
    my $statuses = statuses(mutate(@files));
    return $starts, @$statuses;
}

my $module = "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\n1;\n";

my sub run_test ($test, @options) { return run_files('lib/My.pm' => $module, 't/my.t' => "use v5.38; use Test2::V0;\n$test", @options) }

subtest 'once' => sub {
    is [ run_test("use My; is My::f(1), 2; done_testing;\n") ], [ 1, '2:23 + -> - killed' ], 'a mutant that is noticed';
    is [ run_test("use My; ok My::f(1) < 5; done_testing;\n") ], [ 1, '2:23 + -> - survived' ], 'one that is not';
    is [ run_test("use My; ok 1; done_testing;\n") ], [ 1, '2:23 + -> - not reached' ], 'without any';
    is [ run_test("plan 1; use My; is My::f(1), 2;\n") ], [ 1, '2:23 + -> - killed' ], 'a plan at the start';
    is [ run_test("use My; My::f(1); skip_all 'not today';\n") ], [ 1, '2:23 + -> - survived' ], 'a test that skips all';
    is [ run_test("use My; ok 1; My::f(1); done_testing; STDOUT->flush; require POSIX; POSIX::_exit(0);\n") ], [ 1, '2:23 + -> - killed' ], 'one that ends by itself';
    is [ run_test("use Test2::IPC; use My; subtest one => sub { is My::f(1), 2 }; ok 1; done_testing;\n") ], [ 1, '2:23 + -> - killed' ], 'Test2::IPC';
    is [ run_test("ok 1; require My; is My::f(1), 2; done_testing;\n") ], [ 1, '2:23 + -> - killed' ], 'a module that is loaded late';

    my $leaking = "use My; my \$kept; subtest one => sub { \$kept = My::f(1); ok 1 }; subtest two => sub { is \$kept, 2 }; done_testing;\n";
    is [ run_test($leaking) ], [ 1, '2:23 + -> - survived' ], 'what comes after the last subtest does not matter';
    is [ run_test($leaking, { exact => 1 }) ], [ 2, '2:23 + -> - killed' ], 'but with "exact"';

    my $removing = "use My; use File::Temp; my \$path = File::Temp->new->filename; { open my \$out, '>', \$path or die } ok 1; my \$two = My::f(1); is \$two, 2 if unlink \$path; done_testing;\n";
    is [ run_test($removing) ], [ 1, '2:23 + -> - survived' ], 'a check that only the first process does';
    is [ run_test($removing, { exact => 1 }) ], [ 2, '2:23 + -> - killed' ], 'nor is that a matter with "exact"';
};

subtest 'where the first mutant starts' => sub {
    is [ run_files(
        'lib/My.pm' => "package My; use v5.38;\nsub import (\$class, \$n) { no strict 'refs'; my \$sum = \$n + 1; *{caller . '::sum'} = sub { \$sum } }\n1;\n",
        't/my.t'    => "use v5.38; use Test2::V0; use My (1);\nis sum(), 2;\nis scalar(<DATA>), \"one\\n\";\nis scalar(<DATA>), \"two\\n\";\ndone_testing;\n__DATA__\none\ntwo\n",
    ) ], [ 1, '2:57 + -> - killed' ], 'before the test is compiled';
    is [ run_files(
        'lib/My.pm'    => "package My; use v5.38; use Other;\nour \$n = Other::g(2);\nsub f (\$x) { return \$x + \$n }\n1;\n",
        'lib/Other.pm' => "package Other; use v5.38;\nsub g (\$x) { return \$x * 2 }\n1;\n",
        't/my.t'       => "use v5.38; use Test2::V0; use Other; use My; is My::f(1), 5; done_testing;\n",
    ) ], [ 1, '3:23 + -> - killed', '2:23 * -> / killed' ], 'while another module is loaded';
    is [ run_files(
        'lib/My.pm'    => $module,
        'lib/Other.pm' => "package Other; use v5.38;\nsub g (\$x) { return \$x * 2 }\nsub h (\$x) { return \$x - 2 }\n1;\n",
        't/my.t'       => "use v5.38; use Test2::V0; use My; My::f(1); subtest one => sub { require Other; is Other::g(1), 2; ok Other::h(1) }; subtest two => sub { ok 1 }; done_testing;\n",
    ) ], [ 1, '2:23 + -> - survived', '2:23 * -> / killed', '3:23 - -> + survived' ], 'before another one is loaded';
    is [ run_files(
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\nsub g (\$n) { return \$n - 1 }\n1;\n",
        't/my.t'    => "use Test2::V0; use My; my \$pid = \$\$; is My::f(1), 2; My::g(1) if \$\$ != \$pid; done_testing;\n",
    ) ], [ 1, '2:23 + -> - killed', '3:23 - -> + not tried' ], 'one that only the process that records could start';
    is [ run_test(<<'PERL') ], [ 1, '2:23 + -> - not tried' ], 'never, while the test has a process';
use My;
use POSIX ();
my $pid = fork // die;
if (!$pid) { sleep 1; POSIX::_exit(0) }
My::f(1);
is waitpid($pid, 0), $pid;
done_testing;
PERL
};

subtest 'temporary files' => sub {
    my $directory      = File::Temp->newdir;
    local $ENV{TMPDIR} = "$directory";
    is [ run_test(<<'PERL') ], [ 1, '2:23 + -> - survived' ], 'made before and after the first mutant starts';
use My;
use File::Temp;
my $before = File::Temp->newdir;
my ($handle, $path) = File::Temp::tempfile(UNLINK => 1);
My::f(1);
my $after = File::Temp->newdir;
ok -d $before;
ok -d $after;
ok -f $path;
done_testing;
PERL
    opendir my $listing, $directory or die $!;
    is [ grep { !/\A\./ } readdir $listing ], [], 'none is left';
};

subtest 'a process that the test leaves behind' => sub {
    my $directory      = File::Temp->newdir;
    local $ENV{MARKER} = "$directory/marker";
    is [ run_test(<<'PERL') ], [ 1, '2:23 + -> - survived' ], 'with one mutant';
use My;
use POSIX ();
my $pid = $$;
ok My::f(1) < 5;
my $name = $$ == $pid ? 'test' : 'other';
if (!(fork // die)) {
    sleep 1;
    open my $out, '>>', $ENV{MARKER} or die;
    syswrite $out, $name;
    POSIX::_exit(0);
}
done_testing;
PERL
    sleep 2;
    open my $in, '<', $ENV{MARKER} or die $!;
    is [ <$in> ], ['test'], 'only the one of the test itself goes on';
};

subtest 'more than once' => sub {
    my $busy = 'my $end = 0.3 + (times)[0]; while ((times)[0] < $end) { 1 for 1 .. 10000 }';
    my $less = $busy =~ s/0\.3/0.15/r;    # it has to end within the patience, also on a busy machine
    is [ run_test("use My; ok 1; is My::f(1), 2; $busy done_testing;\n") ], [ 2, '2:23 + -> - killed' ], 'a slow test gets its mutants later';
    is [ run_files(
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\nsub g (\$n) { while (\$n) { \$n-- } return 1 }\n1;\n",
        't/a.t'     => "use Test2::V0; use My; ok 1; is My::f(1), 2; $busy is My::g(0), 1; done_testing;\n",
        't/b.t'     => "use Test2::V0; use My; ok 1; is My::f(1), 2; done_testing;\n",
    ) ], [ 2, '2:23 + -> - killed', '3:13 while -> never while survived' ], 'what the recorder alone has reached';
    is [ run_test("use My; ok 1; pipe my \$in, my \$out or die; ok My::f(1) < 5; $less syswrite \$out, 'x'; END { sysread \$in, my \$got, 1 } done_testing;\n", { patience => 4 }) ],
       [ 2, '2:23 + -> - survived' ], 'one that waits at its end, when it is left';
    is [ run_files(
        'lib/My.pm' => $module,
        't/a.t'     => "use Test2::V0; use My; is My::f(1), 2; $busy done_testing;\n",
        't/b.t'     => "use Test2::V0; use My; is My::f(1), 2; done_testing;\n",
    ) ], [ 2, '2:23 + -> - killed' ], 'or none, after a quick one has noticed them';

    # The first process that reads it takes it from the others, which would wait forever
    my $piped = "use My; ok 1; pipe my \$in, my \$out or die; syswrite \$out, 'x'; is My::f(1), 2; sysread \$in, my \$got, 1; is \$got, 'x'; done_testing;\n";
    is [ run_test($piped, { patience => 0.5 }) ], [ 3, '2:23 + -> - killed' ], 'text in a pipe';
    my $spoiled = mutate('lib/My.pm' => $module, 't/my.t' => "use v5.38; use Test2::V0;\n" . $piped =~ s/is (My::f\(1\)), 2;/$1;/r, { patience => 0.5 });
    is [ map { $_->{reason} } $spoiled->{broken}->@* ], ['it fails when Test2::Mutation watches it'], 'a mutant that takes it';

    # What records is not the process that the test has started in
    is [ run_test(<<'PERL') ], [ 3, '2:23 + -> - timeout' ], 'a test that waits for a signal to that one';
use My;
my $pid   = $$;
my $count = 0;
$SIG{USR1} = sub { $count++ };
My::f(1);
kill USR1 => $pid;
select undef, undef, undef, 0.01 until $count;
ok 1;
done_testing;
PERL
    is [ run_test(<<'PERL') ], [ 3, '2:23 + -> - killed' ], 'one that ends it by a signal';
use My;
my $pid = $$;
my $two = My::f(1);
kill USR1 => $pid if $two == 2 && $$ != $pid;
is $two, 2;
done_testing;
PERL
};

done_testing;
