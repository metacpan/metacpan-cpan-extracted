package Test2::Mutation;
use v5.38;

use File::Find ();
use File::Spec ();
use File::Temp ();
use List::Util qw(min);
use Test2::Mutation::Diff qw(read_diff);
use Test2::Mutation::Marks;
use Test2::Mutation::Mutators qw(changed_lines describe);
use Test2::Mutation::Pool;
use Test2::Mutation::Report qw(STATUSES rank_of read_report);

our $VERSION = "v0.0.4";

# How long a mutant takes at most, in seconds of the CPU, to be tried before the other tests are known
use constant QUICK => 0.1;

# With several jobs, how long all of them take at most, when each needs the rest of the test. More are better shared.
use constant MOST => 3;

# Another process is worth it when its mutants need this many times as long as the whole test, which it runs as well
use constant ENOUGH => 8;

sub new ($class, %options) {
    my $self = bless {
        include => $options{include} // ['lib'],
        files   => [ map { File::Spec->abs2rel($_) } ($options{files} // [ _find('lib', qr/\.pm\z/) ])->@* ],
        tests   => $options{tests}   // [ _find('t', qr/\.t\z/) ],
        timeout => $options{timeout} // 5,
        exact   => $options{exact},
        jobs    => $options{jobs} // 1,
        # For the tests of this module: the seconds after which a test may be stuck
        patience => $options{patience} // 30,
    }, $class;
    die "No module to change\n" if !$self->{files}->@*;
    die "No test to run\n" if !$self->{tests}->@*;
    die "$self->{jobs}: not a number of jobs\n" if $self->{jobs} !~ /\A[1-9][0-9]*\z/;
    $self->_check_paths;
    $self->_look_only_at(read_diff($options{in_diff})) if defined $options{in_diff};
    return $self;
}

sub _check_paths ($self) {
    for my $path ($self->{files}->@*, $self->{tests}->@*) {
        die "$path: no such file\n" if !-f $path
    }
    # They would end a value for the processes that run the tests
    for my $path ($self->{files}->@*) {
        die "$path: a name with a tab or a line end cannot be used\n" if $path =~ /[\t\n]/
    }
}

# The files may be left without any
sub _look_only_at ($self, $changed) {
    my %is_file = map { $_ => 1 } $self->{files}->@*;
    my %lines;
    for my $change (@$changed) {
        my ($path) = grep { $is_file{$_} } map { File::Spec->abs2rel($_) } $change->{paths}->@* or next;
        my @source = map { s/\r?\n\z//r } split /(?<=\n)/, _read_file($path);
        for my $number (sort { $a <=> $b } keys $change->{lines}->%*) {
            my $line = $source[ $number - 1 ];
            die "$path:$number: the diff has another line here, so it is not about this version\n"
                if !defined $line || $line ne $change->{lines}{$number} =~ s/\r\z//r;
            $lines{$path}{$number} = 1;
        }
    }
    $self->{lines} = { map { $_ => [ sort { $a <=> $b } keys $lines{$_}->%* ] } keys %lines };
    $self->{files} = [ grep { $lines{$_} } $self->{files}->@* ];
    return;
}

sub _find ($directory, $pattern) {
    my @found;
    File::Find::find({ no_chdir => 1, wanted => sub { push @found, $_ if /$pattern/ && -f } }, $directory) if -d $directory;
    return sort @found;
}

# What "require" is given for a file: Price.pm for lib/Price.pm
sub _name_of ($self, $path) {
    for my $directory (sort { length $b <=> length $a } $self->{include}->@*, 'lib') {
        my $prefix = File::Spec->abs2rel($directory) . '/';
        $prefix = '' if $prefix eq './';
        return substr $path, length $prefix if index($path, $prefix) == 0;
    }
    die "$path: not in " . join(', ', $self->{include}->@*) . "\n";
}

# Returns { mutants => [{ path, line, column, text, replacement, status, test }], broken => [{ test, reason, output }], unused => [path] }
sub run ($self) {
    return { mutants => [], broken => [], unused => [] } if !$self->{files}->@*;
    local ($,, $\, $/) = (undef, undef, "\n");    # for all the files in between, also with perl -l
    my $directory = File::Temp->newdir;
    my %name_of   = map { $_ => $self->_name_of($_) } $self->{files}->@*;
    my @files     = map { [ 'file', $name_of{$_}, $_ ] } sort keys %name_of;
    push @files, map { [ 'lines', $_, $self->{lines}{$_}->@* ] } sort keys $self->{lines}->%* if $self->{lines};
    my @limits = ([ 'timeout', $self->{timeout} ], [ 'patience', $self->{patience} ]);
    my $pool   = Test2::Mutation::Pool->new($self->%{ qw(jobs include patience) }, directory => $directory);
    my (%mutants, @results, @broken, %is_loaded);

    # With the lines of the configuration, and what to do with the result
    my $watched = sub ($test, $configuration, $done) {
        return {
            test          => $test,
            configuration => sub ($report) { ([ 'report', $report ], @files, @$configuration) },
            done          => sub ($run) {
                my $result = read_report($run->{report});
                $is_loaded{$_} = 1 for $result->{loaded}->@*;
                # Only when the process that waits for it was killed. To send it to -1 would mean all processes.
                kill KILL => -$result->{recorder} if ($result->{recorder} // 0) > 1 && !$result->{outcome};
                $done->($result, $run);
            },
        };
    };
    my $known = sub { grep { $mutants{$_}{status} =~ /\A(?:killed|timeout)\z/ } sort keys %mutants };
    my $add   = sub ($test, $result) {
        push @results, [ $test, $result ];
        for my $id (keys $result->{mutants}->%*) {
            my $mutant = $mutants{$id} //= { $result->{mutants}{$id}->%* };
            my $status = $result->{status}{$id} // next;    # another process has it
            $mutant->@{ qw(status test) } = ($status, $test) if rank_of($status) > rank_of($mutant->{status});
        }
    };
    # Nothing of it counts any more
    my $drop = sub ($test) {
        my @left = grep { $_->[0] ne $test } splice @results;
        %mutants = ();
        $add->(@$_) for @left;
    };
    my $give_up = sub ($test, $reason, $output) {
        push @broken, my $broken = { test => $test, reason => $reason, output => $output };
        return $broken;
    };
    # Often as a mutant has changed what the test needs, such as a file
    my $is_failing = 'it fails when Test2::Mutation watches it';

    # A quick test gets its mutants at once. A slow one is only recorded: this tells which mutations make a
    # difference there, and how long is too long.
    my (%recorded, %times);
    my $look_at = sub ($test, $outcome, $result, $run) {
        if ($run->{status}) {
            my $broken = $give_up->($test, $is_failing, _read_file($run->{output}));
            my $done   = sub ($run) {
                $broken->@{ qw(reason output) } = ('it fails without any mutation', _read_file($run->{output})) if $run->{status};
            };
            $pool->add_next(sub { return { test => $test, done => $done } });
        } elsif ($result->{error}) {
            $give_up->($test, $result->{error}, _read_file($run->{output}))
        } elsif ($outcome eq 'tried') {
            $add->($test, $result)
        } else {
            ($recorded{$test}, $times{$test}) = ($result, [ $run->@{ qw(cpu elapsed) } ])
        }
    };
    for my $test ($self->{tests}->@*) {
        my $done = sub ($result, $run) {
            # Without a recorder there was no mutant to start
            my $outcome = $result->{outcome} // ($result->{recorder} ? 'failed' : $self->{exact} ? 'recorded' : 'tried');
            $outcome       = 'failed' if $result->{recorder} && $outcome eq 'tried' && ($run->{status} || $result->{error});
            $run->{status} = 0 if $outcome eq 'later';    # it was left in the middle
            return $look_at->($test, $outcome, $result, $run) if $outcome ne 'failed';
            # The test may not like to go on in another process
            $pool->add_next(sub { return $watched->($test, [ ['record'] ], sub (@values) { $look_at->($test, 'recorded', @values) }) });
        };
        $pool->add(sub {
            my @configuration = (@limits, $self->{exact} ? ['record'] : [ 'split', QUICK, $self->{jobs} > 1 ? MOST : () ], map { [ 'known', $_ ] } $known->());
            return $watched->($test, \@configuration, $done);
        });
    }
    $pool->run;

    # The slow ones start again. The quickest go first, as a mutant that one of them notices is not tried again. When
    # there is enough to do, several processes run the same test, and each mutant is for the first one that gets to it.
    my @ids   = sort keys %{ { map { $_->{mutants}->%* } values %recorded } };
    my $marks = @ids && Test2::Mutation::Marks->new("$directory/marks", [ sort keys %recorded ], \@ids);
    my (%tried, %has_run, %is_alone);
    my %left      = map { $_ => {} } keys %recorded;    # to another process, or as it was known before
    my $forgotten = 0;
    my $plan;
    $plan = sub ($test) {
        my $recorded = $recorded{$test};
        my %is_done  = map { $_ => 1 } $known->(), keys $tried{$test}->%*;
        my @to_try   = grep { !$is_done{$_} } keys %{ $has_run{$test} ? $left{$test} : $recorded->{differs} };
        if (!@to_try) {
            $add->($test, $recorded) if !$has_run{$test};
            return
        }

        my ($seconds) = $times{$test}->@*;
        my $rest          = $recorded->{rest} // $seconds;
        my $shares        = $is_alone{$test}  || !$seconds ? 1 : min($self->{jobs}, 1 + int(@to_try * $rest / $seconds / ENOUGH));
        my $running       = $shares;
        my $seen          = $self->{exact} ? {} : $recorded->{seen};
        my @configuration = (
            @limits,
            [ 'times', $times{$test}->@* ],
            (map { [ 'seen', $_, $seen->{$_}->@* ] } sort keys %$seen),
            $marks->configuration($test),
        );
        my (@results, @failure);
        my $use_results = sub {
            $drop->($test) if !$has_run{$test}++;    # it may have counted without a run, when all was known
            for my $result (@results) {
                $add->($test, $result);
                $tried{$test}{$_} = 1 for keys $result->{tried}->%*;
                $left{$test}{$_}  = 1 for keys $result->{left}->%*;
            }
        };
        my $done = sub ($result, $run) {
            push @results, $result;
            @failure = ($run->{status} ? $is_failing : $result->{error}, _read_file($run->{output})) if $run->{status} || $result->{error};
            return if --$running;
            return $use_results->() if !@failure;
            $marks->forget($test);
            $forgotten++;
            # It may not like to run several times at once
            if ($shares > 1) {
                $is_alone{$test} = 1;
                $pool->add_next(sub { $plan->($test) })
            } else {
                $drop->($test);
                $give_up->($test, @failure);
                delete $recorded{$test}
            }
        };
        $marks->free($test, keys $tried{$test}->%*);
        my $start = sub {
            my @known = $known->();
            $left{$test}{$_} = 1 for grep { $recorded->{differs}{$_} } @known;
            return $watched->($test, [ @configuration, map { [ 'known', $_ ] } @known ], $done);
        };
        $pool->add_next($start) for 1 .. $shares;
        return;
    };
    # Once more when a run was of no use, as the other tests may have left a mutant to it
    for (my $count = -1; $count < $forgotten; ) {
        $count = $forgotten;
        for my $test (sort { $times{$a}[0] <=> $times{$b}[0] || $a cmp $b } keys %recorded) {
            $pool->add(sub { $plan->($test) })
        }
        $pool->run;
    }
    undef $plan;    # it refers to itself

    my @sorted = sort { $a->{path} cmp $b->{path} || $a->{line} <=> $b->{line} || $a->{column} <=> $b->{column} || $a->{order} <=> $b->{order} } values %mutants;
    @broken = sort { $a->{test} cmp $b->{test} } @broken;
    return { mutants => \@sorted, broken => \@broken, unused => [ grep { !$is_loaded{$_} } $self->{files}->@* ] };
}

sub _read_file ($path) {
    open my $in, '<', $path or return '';
    local $/;
    return <$in> // '';
}

# As a diff, with all the lines of the file
sub format_mutant ($class, $mutant, $lines) {
    # The first column is 1, as in editors
    my $title = sprintf '%s:%d:%d: %s', $mutant->@{ qw(path line) }, $mutant->{column} + 1, $mutant->{status};
    my $new   = changed_lines($mutant, $lines);
    if (!%$new) {
        my $source = $lines->[ $mutant->{line} - 1 ] =~ s/\R\z//r;
        # The column is in bytes, and some characters are as wide as two
        utf8::decode(my $front = substr $source, 0, $mutant->{column});
        my $marker = ($front =~ s/(\p{East_Asian_Width=W}|\p{East_Asian_Width=F})|[^\t]/$1 ? '  ' : ' '/ger) . '^' x length $mutant->{text};
        return join "\n", "$title: " . describe($mutant), "    $source", "    $marker", '';
    }
    my ($first, $last) = (sort { $a <=> $b } keys %$new)[ 0, -1 ];
    my @diff = map { my $old = $lines->[ $_ - 1 ]; $new->{$_} ? ("-   $old", "+   $new->{$_}") : "    $old" } $first .. $last;
    return join "\n", $title, map({ s/\R\z//r } @diff), '';
}

sub format_summary ($class, $mutants) {
    return "0 mutants.\n" if !@$mutants;
    my %count;
    $count{ $_->{status} }++ for @$mutants;
    my $noticed = ($count{killed} // 0) + ($count{timeout} // 0);
    my $score   = sprintf '%.0f', 100 * $noticed / @$mutants;
    $score = 99 if $score == 100 && $noticed < @$mutants;
    return sprintf "%d mutants: %s. Mutation score: %d%%\n", scalar @$mutants, join(', ', map { "$count{$_} $_" } grep { $count{$_} } STATUSES), $score;
}

1;

__END__

=encoding utf-8

=head1 NAME

Test2::Mutation - Fast mutation testing for Perl

=head1 SYNOPSIS

    # Test all modules in lib with all tests in t
    test2-mutation

    # Only one module
    test2-mutation lib/Price.pm

    # Only the lines that a branch has changed
    git diff --merge-base main | test2-mutation --in-diff -

    # With four processes
    test2-mutation -j 4

See L<test2-mutation> for all options.

=head1 DESCRIPTION

Test2::Mutation is a mutation testing tool. It finds code that your tests run, but do not check. Code coverage cannot
tell you this.

It makes a small change to your code, and runs your tests. The changed code is called a I<mutant>. When a test fails, the
mutant is I<killed>. When all tests pass, it has I<survived>, and you know what your tests miss.

Test2::Mutation works with tests that use L<Test::More> or L<Test2::V0>, and never modifies your files.

For example, here is a module:

    package Price;
    use v5.38;

    sub shipping ($total) {
        return $total >= 5000 ? 0 : 500;
    }

Its tests run all of the code, and pass:

    is Price::shipping(9000), 0,   'free for a big order';
    is Price::shipping(1000), 500, 'not for a small one';

C<test2-mutation -v> makes three mutants of it. Without C<-v>, it does not show the killed ones:

    lib/Price.pm:5:19: survived
    -       return $total >= 5000 ? 0 : 500;
    +       return $total > 5000 ? 0 : 500;

    lib/Price.pm:5:19: killed
    -       return $total >= 5000 ? 0 : 500;
    +       return $total < 5000 ? 0 : 500;

    lib/Price.pm:5:27: killed
    -       return $total >= 5000 ? 0 : 500;
    +       return !($total >= 5000) ? 0 : 500;

    3 mutants: 2 killed, 1 survived. Mutation score: 67%

No test has an order of exactly 5000, so none fails when C<< >= >> is replaced with C<< > >>. This one kills the mutant:

    is Price::shipping(5000), 0, 'free from 5000 on';

=head1 HOW IT WORKS

Most tools run your tests from the start for every mutant. Test2::Mutation forks in the middle of a test instead:

=over 4

=item 1.

A test file runs as usual, up to the first operator where a mutation makes a difference.

=item 2.

There, the process forks. The child continues with the mutated operator, and the parent waits for the result.

=item 3.

The parent continues without the mutation, up to the next one.

=back

So perl does not start and compile your modules again for every mutant.
See L<docs/design.md|https://github.com/kfly8/Test2-Mutation/blob/main/docs/design.md> for the details.

=head1 PERFORMANCE

This is the time for the tests of some well-known distributions, alone and with all mutants:

=for html <p><a href="https://github.com/kfly8/Test2-Mutation/tree/benchmark"><img src="https://raw.githubusercontent.com/kfly8/Test2-Mutation/benchmark/speed.svg" alt="The time for the tests alone, and with all mutants, by distribution" width="760"></a></p>

This table compares it with other tools, one mutant at a time. All of them get the same small library for dates, in Perl
or in JavaScript, with the same tests:

                                 Tests alone   Mutants   Killed   Time
    Test2::Mutation              0.08 s        157       96%      1.0 s
    StrykerJS 10.2.0             0.32 s        143       96%      1.7 s
    Devel::Mutator 0.03          0.08 s        104       97%      16 s
    App::Test::Generator 0.57    0.08 s        90        96%      20 s

StrykerJS is set to make only the kinds of mutations that Test2::Mutation has. The times do not include waiting for mutants
that never end: 50 seconds for Devel::Mutator, and 110 for App::Test::Generator. The table is from GitHub Actions, in
December 2026. The L<benchmark page|https://github.com/kfly8/Test2-Mutation/tree/benchmark> has the latest results.

=head1 MUTATIONS

These operators and conditions are mutated:

    Code                            Mutation                         Example
    ==  !=  eq  ne                  the opposite                     ==  to  !=
    <  <=  >  >=  lt  le  gt  ge    the boundary, and the opposite   >=  to  >  and  <
    +  -  *  /  %  **  +=  -=  ...  another operator                 +   to  -
    &&  ||  and  or  &&=  ||=       the other one                    &&  to  ||
    //  //=                         &&  and  &&=                     //  to  &&
    if  unless  elsif  ?:           the opposite condition           if  to  unless
    while  until  for (;;)          the loop ends at once            ($x)  to  ($x) and 0

=head1 CAVEATS

B<Mutants really run.> When a mutation changes the condition around code that deletes files or calls a server, that code
runs, even if your tests never do this. Use a container for such code. A mutant can also use a lot of memory before it is
stopped.

A mutant uses the same files, databases and servers as the test that it comes from. When this makes the test fail, the
test is reported and not used.

This module is experimental. Its output and its methods may change.

=head1 LIMITATIONS

=over 4

=item * Run C<test2-mutation> with Perl 5.38 or later. Your modules can still support older versions.

=item * C<fork> is required. Windows is not supported.

=item * Only code in subs is mutated.

=item * C<!>, C<++>, constants and code in a string C<eval> are not mutated.

=item * Operators added by other modules are not mutated.

=item * A mutant may do the same as the original code. No test can kill it.

=item * When a subtest depends on an earlier one, C<--exact> is needed.

=item * A test that checks how long something really takes may fail, because the mutants run in the meantime. Replace the clock in it.

=back

=head1 METHODS

The command L<test2-mutation> uses these.

=head2 new

    my $mutation = Test2::Mutation->new(
        files   => ['lib/Price.pm'],    # to mutate, by default all modules in lib
        tests   => ['t/price.t'],       # by default all tests in t
        include => ['lib'],             # where the modules are
        in_diff => $diff,               # only mutate the lines of this unified diff
        jobs    => 1,                   # how many processes run at the same time
        timeout => 5,                   # how many seconds a mutant may wait
        exact   => 0,                   # see --exact of the command
    );

=head2 run

    my $result = $mutation->run;

    $result->{mutants};    # [{ path, line, column, text, replacement, status, test }, ...]
    $result->{broken};     # [{ test, reason, output }, ...], the tests that cannot be used
    $result->{unused};     # ['lib/Other.pm', ...], the modules that no test loads

C<column> starts from 0. L<test2-mutation/OUTPUT> explains each C<status>.

=head1 SEE ALSO

=over 4

=item * L<Test2::Tools::FastCheck> - Property-based testing, which finds inputs that break your code

=item * L<Devel::Mutator>, L<App::Test::Generator> - Other tools for mutation testing in Perl

=item * L<B::SourceMap> - Finds the operators for this module

=back

=head1 LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kobaken E<lt>kentafly88@gmail.comE<gt>

=cut
