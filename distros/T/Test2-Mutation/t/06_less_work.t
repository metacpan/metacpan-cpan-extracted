# What is left out to be quick
use v5.38;
use Test2::V0;

use lib 't/lib';
use Project qw(mutate statuses);
use File::Temp ();

# The statuses of the mutants of one module, with one test
my sub mutants ($module, $test) {
    return statuses(mutate('lib/My.pm' => "package My; use v5.38;\n$module\n1;\n", 't/my.t' => "use v5.38; use Test2::V0;\n$test\ndone_testing;\n"));
}

# How often something runs is seen in a file. There is nothing to mutate in it.
my $append = q(sub append ($name) { open my $out, '>>', $name; syswrite $out, '.' } );

my sub size_after ($name, @arguments) {
    my $directory = File::Temp->newdir;
    my $result    = mutate(map { ref ? $_ : s/FILE/$directory\/$name/r } @arguments);
    return statuses($result), -s "$directory/$name";
}

subtest 'no waiting for a loop that never ends' => sub {
    # The test computes for half a second, so the clock lets the mutant do it for more than 1.5. The timeout is for
    # another clock, which goes on while a busy machine does something else.
    my $busy  = 'my $end = 0.5 + (times)[0]; while ((times)[0] < $end) { 1 for 1 .. 10000 }';
    my @files = (
        'lib/My.pm' => "package My; use v5.38;\nsub f (\$n) { my \$i = 0; until (\$i == \$n) { \$i += 1 } return \$i }\n1;\n",
        't/my.t'    => "use Test2::V0; use My; is My::f(3), 3; $busy done_testing;\n",
    );
    my %seconds;
    for my $exact (0, 1) {
        my $before = (times)[2];
        like statuses(mutate(@files, { exact => $exact, timeout => 60 })), [ qr/until/, qr/ == -> != killed/, qr/ \+= -> -= timeout/ ], "it is noticed, exact => $exact";
        $seconds{$exact} = (times)[2] - $before;
    }
    ok $seconds{0} < $seconds{1} - 0.8, 'counting is quicker than the clock' or diag "$seconds{0} $seconds{1}";

    is mutants('sub f () { my $i = 1; while ($i > 0 && $i < 2000) { $i -= 1 } return 1 }', 'use My; is My::f(), 1;')->[-1], '2:55 -= -> += survived', 'a loop that takes longer, but ends';

    # Without a mutation nobody has counted what the child does
    is mutants('sub f ($n) { return $n + 1 }', 'use My; My::f(1); my $pid = fork // die; if (!$pid) { My::f($_) for 1 .. 200_000; require POSIX; POSIX::_exit(0) } waitpid $pid, 0; is $?, 0;')->[0],
       '2:23 + -> - survived', 'a process of the test that does much more';
};

subtest 'the first failure' => sub {
    my $module = "package My; use v5.38;\n$append\nsub import (\$class, \$n = 1) { \$My::two = \$n + 1 }\nsub f (\$n) { return \$n + 1 }\n1;\n";
    my %test   = (
        'the first assertion'                => "use My (); is My::f(1), 2;",
        'after another one'                  => "use My (); ok 1; is My::f(1), 2;",
        'in a subtest, before any assertion' => "use My (); subtest one => sub { is My::f(1), 2 };",
        'before any assertion'               => "use My (); my \$two = My::f(1); ok 1; is \$two, 2;",
    );
    # Once to record, and once by the parent of the mutant
    for my $class ('Test2::V0', 'Test::More') {
        for my $when (sort keys %test) {
            my ($statuses, $times) = size_after('visits', 'lib/My.pm' => $module, 't/my.t' => "use v5.38; use $class; $test{$when} My::append('FILE'); done_testing;\n");
            is [ $statuses->[-1], $times ], [ '4:23 + -> - killed', 2 ], "$class: $when";
        }
        my ($statuses, $times) = size_after('visits', 'lib/My.pm' => $module, 't/my.t' => "use v5.38; use My (1); use $class; is \$My::two, 2; My::append('FILE'); done_testing;\n");
        is [ $statuses->[0] =~ s/.* //r, $times ], [ 'killed', 2 ], "$class: before it is loaded";
    }
};

subtest 'the end of the last subtest that matters' => sub {
    my $module = "package My; use v5.38;\n$append\nour \$kept = 0;\nsub f (\$n) { \$kept = \$n + 1; return 5 }\n1;\n";

    my sub run_with ($test, $options = {}) {
        my ($statuses, $times) = size_after('visits', 'lib/My.pm' => $module, 't/my.t' => "use v5.38; $test done_testing;\n", $options);
        is scalar @$statuses, 1, 'one mutant' if @$statuses != 1;
        return $statuses->[0] =~ s/.* //r, $times;
    }

    my $two = "subtest two => sub { My::append('FILE'); ok 1 };";
    for my $class ('Test2::V0', 'Test::More') {
        my $use = "use $class; use My;";
        # Once to record, and once by the parent of the mutant
        is [ run_with("$use subtest one => sub { is My::f(1), 5 }; $two") ], [ 'survived', 2 ], "$class: a mutant ends there";
        is [ run_with("$use subtest one => sub { is My::f(1), 5 }; $two", { exact => 1 }) ], [ 'survived', 3 ], "$class: but not with 'exact'";
        is [ run_with("$use subtest one => sub { is My::f(1), 5 }; $two subtest three => sub { My::f(1); ok 1 };") ], [ 'survived', 3 ], "$class: it goes on when a later one runs the code";
        is [ run_with("$use subtest one => sub { is My::f(1), 5; is \$My::kept, 2 }; $two") ], [ 'killed', 2 ], "$class: a failure at the end of the subtest";
        is [ run_with("$use my \$five = My::f(1); $two subtest three => sub { is \$My::kept, 2 };") ], [ 'killed', 3 ], "$class: outside of the subtests it goes on";
        is [ run_with("$use subtest one => sub { subtest inside => sub { My::f(1); ok 1 }; is \$My::kept, 2 }; $two") ], [ 'killed', 2 ], "$class: a subtest in another one does not count";

        is [ run_with("$use my \$five; subtest none => sub { plan(skip_all => 'later') }; \$five = My::f(1); $two is \$My::kept, 2;") ], [ 'killed', 3 ], "$class: a subtest that is skipped has an end, too";
        is [ run_with("$use eval { subtest one => sub { plan(tests => 1); ok 1; die if (My::f(1), \$My::kept)[1] != 2 }; 1 } or BAIL_OUT('no');") ], [ 'killed', undef ], "$class: an exception after the last test of a subtest"
                if $class eq 'Test::More';

        is [ run_with("$use subtest one => sub { My::f(1); ok 1 }; subtest two => sub { waitpid fork || do { My::f(1); exit(\$My::kept != 2) }, 0; is \$?, 0 };") ], [ 'killed', undef ], "$class: a process of a later one runs the code";

        my $leaking = "$use subtest one => sub { is My::f(1), 5 }; subtest two => sub { My::append('FILE'); is \$My::kept, 2 };";
        is [ run_with($leaking) ], [ 'survived', 2 ], "$class: what a subtest leaves for another one is not seen";
        is [ run_with($leaking, { exact => 1 }) ], [ 'killed', 3 ], "$class: but with 'exact'";
    }
};

done_testing;
