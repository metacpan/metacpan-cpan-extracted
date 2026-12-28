use v5.38;
use Test2::V0;

use Cwd qw(getcwd);
use File::Temp ();
use POSIX ();
use Test2::Mutation;

my $home   = getcwd();
my @inc    = map { m{\A/} ? $_ : "$home/$_" } grep { !ref } @INC;
my $script = "$home/script/test2-mutation";

my sub read_file ($path) { open my $in, '<', $path or die "$path: $!"; return join '', <$in> }

# Returns the output, the errors and the exit status
my sub command ($directory, @arguments) {
    my $temporary = File::Temp->newdir;
    my $pid       = fork // die $!;
    if (!$pid) {
        chdir($directory =~ m{\A/} ? $directory : "$home/$directory") or die $!;
        $ENV{PERL5LIB} = join ':', @inc;
        open STDOUT, '>', "$temporary/output" or die $!;
        open STDERR, '>', "$temporary/errors" or die $!;
        exec $^X, $script, @arguments;
    }
    waitpid $pid, 0;
    return read_file("$temporary/output"), read_file("$temporary/errors"), $? >> 8;
}

subtest 'the example of the documentation' => sub {
    my ($output, $errors, $status) = command('eg/price', '-v');
    is $errors, '', 'no error';
    is $status, 1, 'a mutant has survived';
    my $pod = read_file($INC{'Test2/Mutation.pm'}) =~ s/^    //gmr;
    like $pod, qr/\n\n\Q$output\E\n/, 'the output is the one of the documentation' or diag $output;
    my ($code)  = read_file('eg/price/lib/Price.pm') =~ /\A(.*\n})\n/s;
    my ($tests) = read_file('eg/price/t/price.t') =~ /^((?:is .*\n)+)/m;
    like $pod, qr/\n\n\Q$code\E\n/, 'and so is the code';
    like $pod, qr/\n\Q$tests\E\n/, 'and the tests';
    is [ (command('eg/price'))[0] =~ /^lib\S+ (\w+)$/mg ], ['survived'], 'without -v, there are only the others';
};

subtest 'options' => sub {
    my ($output, $errors, $status) = command('eg/price', '-v', '-t', 't/price.t', '-I', 'lib', './lib/Price.pm');
    is scalar(() = $output =~ /^lib\S+ killed$/mg), 2, '-v shows the ones that are killed';

    is [ (command('eg/price/lib', '-I', '.', '-t', '../t/price.t', './Price.pm'))[ 1, 2 ] ], [ '', 1 ], 'a module in the current directory';

    is [ (command('eg/price', '--version'))[ 0, 2 ] ], [ "test2-mutation $Test2::Mutation::VERSION\n", 0 ], '--version';
    is [ command('eg/price', 'lib/None.pm') ], [ '', "test2-mutation: lib/None.pm: no such file\n", 2 ], 'a file that does not exist';
    is [ command('docs') ], [ '', "test2-mutation: No module to change\n", 2 ], 'no module';
};

subtest '--in-diff' => sub {
    my $temporary = File::Temp->newdir;

    my sub with_diff ($diff) {
        open my $out, '>', "$temporary/diff" or die $!;
        print $out $diff;
        close $out or die $!;
        my @from_file = command('eg/price', '--in-diff', "$temporary/diff");
        open my $input, '<&', \*STDIN or die $!;
        open STDIN, '<', "$temporary/diff" or die $!;
        my @from_input = command('eg/price', '--in-diff', '-');
        open STDIN, '<&', $input or die $!;
        is \@from_input, \@from_file, 'the same from the standard input';
        return \@from_file;
    }

    my ($line) = grep { /return/ } split /^/, read_file('eg/price/lib/Price.pm');
    is with_diff("+++ b/lib/Price.pm\n@@ -4,0 +5 @@\n+$line"), [ match qr/^3 mutants: 2 killed, 1 survived\./m, '', 1 ], 'a line with mutants';
    is with_diff("+++ b/lib/Price.pm\n@@ -0,0 +1 @@\n+package Price;\n"), [ "The diff changes nothing that could have a mutant.\n", '', 0 ], 'one without';
    is with_diff(''), [ "The diff changes nothing that could have a mutant.\n", '', 0 ], 'no change';
    is with_diff("lib/Price.pm\n"), [ '', "test2-mutation: not a unified diff\n", 2 ], 'something else';
    is [ command('eg/price', '--in-diff', 'lib') ], [ '', "test2-mutation: lib: Is a directory\n", 2 ], 'a directory';
    is [ command('eg/price', '--in-diff', 'none.diff') ], [ '', "test2-mutation: none.diff: No such file or directory\n", 2 ], 'no such file';
};

my sub write_file ($path, $content) { open my $out, '>', $path or die "$path: $!"; print $out $content; close $out or die $! }

my sub wait_until ($seconds, $is_done) {
    for (1 .. 20 * $seconds) {
        return 1 if $is_done->();
        select undef, undef, undef, 0.05
    }
    return 0
}

subtest 'a test that cannot be used' => sub {
    my sub errors ($test) {
        my $project = File::Temp->newdir;
        mkdir "$project/$_" or die $! for qw(lib t);
        write_file("$project/lib/My.pm", "package My; use v5.38;\nsub f (\$n) { return \$n >= 1 }\n1;\n");
        write_file("$project/t/my.t", "use Test2::V0; use My;\n$test");
        my (undef, $errors, $status) = command("$project");
        is $status, 2, 'the exit status tells it';
        return $errors;
    }

    my $many = "ok 1, 'passed' for 1 .. 30;\n";
    is errors("${many}subtest first => sub {\n${many}ok My::f(0), 'wrong';\n$many};\n${many}done_testing;\n"), <<~'TEXT', 'what has failed, and not what has passed';

        t/my.t: it fails without any mutation
            not ok 31 - first {
                not ok 31 - wrong
                # Failed test 'wrong'
                # at t/my.t line 5.
            # Failed test 'first'
            # at t/my.t line 7.
        TEXT
    unlike errors("use Test::More ();\nTest::More::subtest(passed => sub { Test::More::ok(1) });\nok 0;\ndone_testing;\n"), qr/passed|ok 1/, 'the same with Test::More';
    like errors("${many}die 'no file';\n"), qr/^    no file at t\/my\.t line 3\.$/m, 'why it has died';
    like errors("plan 31;\n$many"), qr/^    # Did not follow plan: expected 31, ran 30\.$/m, 'a wrong plan';
};

# A distribution with these tests, which sleep when the condition is true, and first write their process and its parent
my sub waiting_project ($is_waiting, $before, @tests) {
    my $project = File::Temp->newdir;
    mkdir "$project/$_" or die $! for qw(lib t tmp);
    write_file("$project/lib/My.pm", "package My; use v5.38;\nsub f (\$n) { return \$n >= 1 }\n1;\n");
    write_file("$project/t/$_.t", <<~PERL) for @tests;
        use Test2::V0;
        use My;
        $before
        if ($is_waiting) {
            open my \$out, '>', "new-\$\$" or die;
            print \$out join ' ', \$\$, getppid;
            close \$out;
            rename "new-\$\$", 'processes-$_';
            sleep 30;
        }
        ok 1;
        done_testing;
        PERL
    return $project;
}

# Returns its process
my sub start_command ($project, $signal, @options) {
    my $pid = fork // die $!;
    return $pid if $pid;
    chdir $project or die $!;
    $ENV{PERL5LIB} = join ':', @inc;
    $ENV{TMPDIR}   = "$project/tmp";
    $SIG{$signal}  = 'DEFAULT';
    open STDOUT, '>', "$project/output" or die $!;
    open STDERR, '>&', \*STDOUT or die $!;
    exec $^X, $script, @options;
}

my sub check_signal ($signal, $when, $is_waiting, $before = '', @options) {
    my @tests   = @options ? qw(my your) : 'my';
    my $project = waiting_project($is_waiting, $before, @tests);
    my $pid     = start_command($project, $signal, @options);
    wait_until(20, sub { !grep { !-e "$project/processes-$_" } @tests }) or diag read_file("$project/output");
    kill $signal => $pid;
    # The test would take 30 seconds, and a mutant 5
    my $status;
    wait_until(4.5, sub { waitpid($pid, POSIX::WNOHANG) && defined($status = $?) }) or kill KILL => $pid;
    is $status && $status & 127, { INT => 2, TERM => 15, HUP => 1 }->{$signal}, "SIG$signal $when: it ends by the signal";

    my @processes = grep { $_ != $$ } map { split / /, read_file("$project/processes-$_") } @tests;
    ok wait_until(0.5, sub { !kill 0 => @processes }), 'and so does each test' or kill KILL => @processes;
    is [ glob "$project/tmp/*" ], [], 'no file is left';
}

# A signal of the terminal gets to all the processes, but one of "kill" only to the command
subtest 'when it is told to stop' => sub {
    my %when = (
        'without a mutation' => ['1'],
        'in a mutant'        => ['!My::f(1)'],
        'in two tests'       => [ '!My::f(1)', '', '-j2' ],
    );
    for my $when (sort keys %when) {
        check_signal($_, $when, $when{$when}->@*) for qw(INT TERM HUP);
    }
    my %ignoring = (
        'without a mutation, and ignored' => [ '1', q($SIG{TERM} = 'IGNORE';) ],
        'in a mutant, and ignored'        => [ '!My::f(1)', q($SIG{TERM} = 'IGNORE';) ],
        'in a mutant, and blocked'        => [ '!My::f(1)', q(use POSIX (); POSIX::sigprocmask(POSIX::SIG_BLOCK, POSIX::SigSet->new(POSIX::SIGTERM));) ],
    );
    check_signal('TERM', $_, $ignoring{$_}->@*) for sort keys %ignoring;
};

done_testing;
