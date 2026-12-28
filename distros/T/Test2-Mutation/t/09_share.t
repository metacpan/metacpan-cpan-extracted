# Several processes that run the same test file, each for some of its mutants
use v5.38;
use Test2::V0;

use lib 't/lib';
use Project qw(mutate statuses);
use File::Temp ();
use Test2::Mutation::Pool;

my %starts;
{
    no warnings 'redefine';
    my $start = \&Test2::Mutation::Pool::_start;
    *Test2::Mutation::Pool::_start = sub ($self, $job) { $starts{ $job->{test} }++; $start->($self, $job) };
}

my sub mutate_with ($jobs, @files) { %starts = (); return mutate(@files, { jobs => $jobs }) }

# Enough for the test to be a slow one
my $busy     = 'my $end = 0.12 + (times)[0]; while ((times)[0] < $end) { 1 for 1 .. 10000 }';
my $module   = "package My; use v5.38;\n" . join('', map { "sub f$_ (\$n) { return \$n + $_ }\n" } 1 .. 40) . "1;\n";
my $calls    = 'my @got = map { My->can("f$_")->(1) } 1 .. 40; is [@got[0 .. 31]], [2 .. 33];';
my @expected = map { my $line = $_ + 1; "$line:" . ($_ < 10 ? 24 : 25) . ' + -> - ' . ($_ <= 32 ? 'killed' : 'survived') } 1 .. 40;

subtest 'each mutant once' => sub {
    my $directory    = File::Temp->newdir;
    local $ENV{ENDS} = "$directory/ends";
    my @files        = ('lib/My.pm' => $module, 't/my.t' => "use v5.38; use Test2::V0; use My; $calls $busy open my \$out, '>>', \$ENV{ENDS} or die; syswrite \$out, '.'; close \$out; done_testing;\n");
    for my $jobs (1, 4) {
        unlink $ENV{ENDS};
        is statuses(mutate_with($jobs, @files)), \@expected, "jobs => $jobs: the statuses";
        # How many depends on the time that the test takes
        ok $jobs == 1 ? $starts{'t/my.t'} == 2 : $starts{'t/my.t'} > 2 && $starts{'t/my.t'} <= 1 + $jobs, 'one start to record, and then up to all the jobs' or diag $starts{'t/my.t'};
        # Also the one that records, and the ones that the mutants come from
        is -s $ENV{ENDS}, 8 + $starts{'t/my.t'}, 'each one that survives has come to the end once';
    }
};

subtest 'a test that cannot run twice at the same time' => sub {
    my $directory    = File::Temp->newdir;
    local $ENV{LOCK} = "$directory/lock";
    my $lock         = 'use Fcntl qw(:flock); open my $lock, ">", $ENV{LOCK} or die; flock $lock, LOCK_EX | LOCK_NB or die "locked"; select undef, undef, undef, 0.2;';
    is statuses(mutate_with(4, 'lib/My.pm' => $module, 't/my.t' => "use v5.38; use Test2::V0; use My; $lock $calls $busy done_testing;\n")), \@expected, 'the statuses';
    ok $starts{'t/my.t'} >= 1 + 2 + 1, 'it has run on its own then' or diag $starts{'t/my.t'};
};

subtest 'a mutant that was left to a test that fails later' => sub {
    my $wait   = 'my sub wait_for ($path) { for (1 .. 200) { return if -e $path; select undef, undef, undef, 0.05 } } my sub make ($path) { open my $out, ">", $path or die }';
    my $result = mutate_with(
        2,
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\n1;\n",
        # The mutant leaves a file behind, and so the test fails, once the other one is done
        't/a.t' => "use v5.38; use Test2::V0; use My; $wait my \$two = My::f(1); make('spoiled') if \$two != 2; is \$two, 2; wait_for('left') if -e 'spoiled'; ok !-e 'spoiled'; $busy done_testing;\n",
        't/b.t' => "use v5.38; use Test2::V0; use My; $wait if (-e 'ran') { wait_for('spoiled'); select undef, undef, undef, 0.3 } make('ran'); is My::f(1), 2; make('left') if -e 'spoiled'; $busy done_testing;\n",
    );
    is [ map { $_->{test} } $result->{broken}->@* ], ['t/a.t'], 'the one that fails';
    is [ map { $_->@{ qw(status test) } } $result->{mutants}->@* ], [ 'killed', 't/b.t' ], 'the other one has tried it then';
    is $starts{'t/b.t'}, 3, 'in another run';
};

# "a" fails as in the last test. "b" has noticed another mutant before, and fails when it runs again.
subtest 'a test that fails when it runs once more' => sub {
    my $wait   = 'my sub wait_for ($path) { for (1 .. 200) { return if -e $path; select undef, undef, undef, 0.05 } } my sub make ($path) { open my $out, ">", $path or die }';
    my $result = mutate_with(
        2,
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\nsub g (\$n) { return \$n + 2 }\n1;\n",
        't/a.t'     => "use v5.38; use Test2::V0; use My; $wait my \$two = My::f(1); make('spoiled') if \$two != 2; is \$two, 2; wait_for('left') if -e 'spoiled'; ok !-e 'spoiled'; $busy done_testing;\n",
        't/b.t'     => "use v5.38; use Test2::V0; use My; $wait ok !-e 'left'; is My::g(1), 3; if (-e 'ran') { wait_for('spoiled'); select undef, undef, undef, 0.3 } make('ran'); is My::f(1), 2; $busy END { make('left') if -e 'spoiled' } done_testing;\n",
        't/c.t'     => "use v5.38; use Test2::V0; use My; ok My::g(1); done_testing;\n",
    );
    is [ map { $_->{test} } $result->{broken}->@* ], [ 't/a.t', 't/b.t' ], 'both fail';
    is [ map { $_->@{ qw(status test) } } $result->{mutants}->@* ], [ 'not reached', E(), 'survived', 't/c.t' ], 'nothing that they have noticed counts';
};

# "a" only notices the mutant when it runs several times at once, which it cannot
subtest 'a mutant that was left to a test that has to run on its own' => sub {
    my $directory    = File::Temp->newdir;
    local $ENV{LOCK} = "$directory/lock";
    my $lock         = 'use Fcntl qw(:flock); open my $lock, ">", $ENV{LOCK} or die; my $is_alone = flock $lock, LOCK_EX | LOCK_NB; my $pid = $$; my sub pause ($seconds) { select undef, undef, undef, $seconds if $$ == $pid }';
    my $result       = mutate_with(
        4,
        'lib/My.pm' => $module,
        't/a.t'     => "use v5.38; use Test2::V0; use My; $lock if (\$is_alone) { pause(0.5) } my \$two = My::f1(1); is \$two, 2 if !\$is_alone; My->can(\"f\$_\")->(1) for 2 .. 40; pause(0.5); ok \$is_alone; $busy done_testing;\n",
        't/b.t'     => "use v5.38; use Test2::V0; use My; $lock pause(1.5) if -e 'ran'; open my \$out, '>', 'ran'; is My::f1(1), 2; $busy done_testing;\n" =~ s/ENV\{LOCK\}/ENV{LOCK} . "b"/r,
    );
    ok $starts{'t/a.t'} >= 1 + 2 + 1, 'it has run several times at once, and then on its own' or diag $starts{'t/a.t'};
    is $result->{broken}, [], 'no test fails on its own';
    is [ $result->{mutants}[0]->@{ qw(status test) } ], [ 'killed', 't/b.t' ], 'the other one has tried it then';
};

subtest 'a module that is loaded twice' => sub {
    my @files = (
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { return \$n + 1 }\n1;\n",
        't/my.t'    => "use v5.38; use Test2::V0; use My; My::f(1); { no warnings 'redefine'; delete \$INC{'My.pm'}; require My } is My::f(1), 2; $busy done_testing;\n",
    );
    for my $exact (0, 1) {
        is statuses(mutate(@files, { exact => $exact, jobs => $_ })), ['2:23 + -> - killed'], "exact => $exact, jobs => $_" for 1, 2
    }

    $files[-1] =~ s/My::f\(1\);/sleep 100 if My::f(1) != 2;/ or die;
    is statuses(mutate(@files)), ['2:23 + -> - killed'], 'also when the first one never ends';
};

done_testing;
