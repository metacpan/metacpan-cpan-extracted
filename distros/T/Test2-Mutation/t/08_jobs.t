# Several test files at the same time
use v5.38;
use Test2::V0;

use lib 't/lib';
use Project qw(mutate statuses);
use File::Temp ();
use Test2::Mutation::Pool;

subtest 'the same result' => sub {
    my @files = (
        'lib/My.pm' => "package My; use v5.38;\n" . join('', map { "sub f$_ (\$n) { return \$n + $_ }\n" } 1 .. 7) . "1;\n",
        (map { ("t/$_.t" => "use Test2::V0; use My; is My::f$_(1), 1 + $_; My::f6(1); done_testing;\n") } 1 .. 5),
        't/slow.t' => "use Test2::V0; use My; is My::f1(1), 2; is My::f7(1), 8; My::f6(1); my \$end = 0.2 + (times)[0]; while ((times)[0] < \$end) { 1 for 1 .. 10000 } done_testing;\n",
    );
    my @expected = ((map { ($_ + 1) . ':24 + -> - killed' } 1 .. 5), '7:24 + -> - survived', '8:24 + -> - killed');
    is statuses(mutate(@files, { jobs => $_ })), \@expected, "jobs => $_" for 1, 2, 10;
};

subtest 'how many' => sub {
    # Each test tells when it starts and ends
    my $directory      = File::Temp->newdir;
    local $ENV{EVENTS} = "$directory/events";
    my $tell           = 'my $tell = sub { open my $out, ">>", $ENV{EVENTS} or die; syswrite $out, $_[0]; close $out };';
    my @files          = ('lib/My.pm' => "package My; 1;\n", map { ("t/$_.t" => "use Test2::V0; $tell \$tell->('+'); select undef, undef, undef, 0.2; \$tell->('-'); ok 1; done_testing;\n") } 1 .. 6);
    for my $jobs (1, 3) {
        unlink $ENV{EVENTS};
        mutate(@files, { jobs => $jobs });
        open my $in, '<', $ENV{EVENTS} or die $!;
        my ($now, $most) = (0, 0);
        for my $event (split //, <$in>) {
            $now += $event eq '+' ? 1 : -1;
            $most = $now if $now > $most
        }
        # On a busy computer the first may have ended when the last one starts
        ok $most <= $jobs && ($jobs == 1 || $most > 1), "at most $jobs at the same time" or diag $most;
    }
};

subtest 'a test that fails' => sub {
    my $result = mutate(
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\nsub g (\$n) { return \$n - 1 }\n1;\n",
        't/a.t'     => "use Test2::V0; use My; is My::f(1), 2; done_testing;\n",
        't/b.t'     => "use Test2::V0; use My; is My::g(1), 0; is My::f(1), 3, 'wrong'; done_testing;\n",
        't/c.t'     => "use Test2::V0; use My; ok My::f(1); done_testing;\n",
        { jobs => 3 },
    );
    is [ map { $_->{test}, $_->{reason} } $result->{broken}->@* ], [ 't/b.t', 'it fails without any mutation' ], 'it is left out';
    like $result->{broken}[0]{output}, qr/wrong/, 'with its own output';
    is [ map { $_->{status} } $result->{mutants}->@* ], [ 'killed', 'not reached' ], 'only the others count';
};

# Without mutations. Each test tells its process, and waits.
my sub pool_of ($directory) {
    open my $out, '>', "$directory/wait.t" or die $!;
    print $out 'open my $out, ">", "$ENV{PROCESSES}/$$" or die; sleep 20;';
    close $out;
    mkdir "$directory/$_" or die $! for qw(processes runs);
    return Test2::Mutation::Pool->new(jobs => 3, include => [], patience => 30, directory => "$directory/runs");
}

my sub processes_in ($directory) { return map { s{.*/}{}r } glob "$directory/processes/*" }

my sub wait_for ($directory, $count) {
    for (1 .. 200) {
        return if processes_in($directory) >= $count;
        select undef, undef, undef, 0.05
    }
}

subtest 'when something goes wrong' => sub {
    my $directory         = File::Temp->newdir;
    local $ENV{PROCESSES} = "$directory/processes";
    my $pool              = pool_of($directory);
    $pool->add(sub { return { test => "$directory/wait.t", done => sub { } } }) for 1, 2;
    $pool->add(sub { wait_for($directory, 2); die "no more processes\n" });
    is dies { $pool->run }, "no more processes\n", 'the error';
    is scalar(my @processes = processes_in($directory)), 2, 'two tests were running';
    ok !kill(0 => @processes), 'and have ended';
};

subtest 'a signal while the tests start' => sub {
    my $directory         = File::Temp->newdir;
    local $ENV{PROCESSES} = "$directory/processes";
    my $pool              = pool_of($directory);
    my $starts            = 0;
    local $SIG{TERM}      = sub { };
    $pool->add(sub { $starts++; return { test => "$directory/wait.t", done => sub { } } });
    $pool->add(sub { wait_for($directory, 1); kill TERM => $$; $starts++; return { test => "$directory/wait.t", done => sub { } } });
    $pool->add(sub { $starts++; return });
    my @started;
    {
        no warnings 'redefine';
        my $start                            = \&Test2::Mutation::Pool::_start;
        local *Test2::Mutation::Pool::_start = sub { push @started, 1; $start->(@_) };
        is dies { $pool->run }, "stopped by SIGTERM\n", 'the signal';
    }
    is [ $starts, scalar @started ], [ 2, 1 ], 'nothing else starts';
    is scalar(my @processes = processes_in($directory)), 1, 'one test was running';
    ok !kill(0 => @processes), 'and has ended';
};

subtest 'the files of a run' => sub {
    my $directory = File::Temp->newdir;
    my $pool      = pool_of($directory);
    open my $out, '>', "$directory/quick.t" or die $!;
    print $out 'print "hello\n"';
    close $out;
    my @found;
    $pool->add(sub { return { test => "$directory/quick.t", done => sub ($run) { open my $in, '<', $run->{output} or die $!; push @found, <$in> } } });
    $pool->run;
    is \@found, ["hello\n"], 'they are there at its end';
    is [ glob "$directory/runs/*" ], [], 'and not later';
};

like dies { mutate('lib/My.pm' => "1;\n", 't/a.t' => "1;\n", { jobs => 0 }) }, qr/\A0: not a number of jobs$/m, 'a wrong number';

done_testing;
