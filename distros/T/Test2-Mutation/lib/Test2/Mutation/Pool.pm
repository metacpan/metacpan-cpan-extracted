package Test2::Mutation::Pool;
use v5.38;

use Config qw(%Config);
use File::Path ();
use File::Spec ();
use POSIX ();
use Time::HiRes ();
use Test2::Mutation::Report qw(read_report);

# Runs test files, some of them at the same time
sub new ($class, %options) {
    return bless { %options{ qw(jobs include patience directory) }, count => 0, waiting => [], running => {} }, $class;
}

# The job is a function, as what it needs may only be known when its turn comes. It returns nothing when there is
# nothing to run, or { test, done } and maybe a configuration for Test2::Mutation::Worker: a function that gets the
# path of the report, and returns the lines. "done" gets { status, cpu, elapsed, output, report }: the exit status, the
# seconds of the CPU and of the clock, and the paths of two files that are gone afterwards.
sub add ($self, $job) { push $self->{waiting}->@*, $job }

# The same, before all that wait
sub add_next ($self, $job) { unshift $self->{waiting}->@*, $job }

# Returns when nothing is left. Dies when a signal has stopped it, and stops the tests when anything else goes wrong.
sub run ($self) {
    my ($signal, $error);
    {
        # The tests do not get a signal that is only for this process, and would go on
        my @stops          = grep { ($SIG{$_} // '') ne 'IGNORE' } qw(INT TERM HUP);
        local @SIG{@stops} = (sub ($name) { $signal //= $name }) x @stops;
        # A test that ends between the last look and the next sleep has to end that, too
        pipe my $ended, my $end or die "pipe: $!";
        $_->blocking(0) for $ended, $end;
        my $handler      = $SIG{CHLD};
        local $SIG{CHLD} = sub { syswrite $end, '.'; $handler->(@_) if ref $handler eq 'CODE' };

        eval { $self->_run_until(\$signal, $ended); 1 } or $error = $@;
        if ($signal || defined $error) {
            $self->_stop($signal // 'TERM');
            $self->@{ qw(waiting running) } = ([], {});    # the jobs may refer to the pool
        }
    }
    die $error if defined $error && !$signal;
    return if !$signal;
    File::Path::remove_tree($self->{directory});
    kill $signal => $$;
    die "stopped by SIG$signal\n";
}

# Until nothing is left, or there is a signal. The pipe has something to read when a test may have ended.
sub _run_until ($self, $signal, $ended) {
    while (!$$signal) {
        $self->_start_some($signal);
        return if !$self->{running}->%*;
        vec(my $ready = '', fileno $ended, 1) = 1;
        sysread $ended, my $ignored, 1000 if !$$signal && select($ready, undef, undef, 0.05) > 0;
        $self->_look_at($_) for grep { !$$signal } sort { $a <=> $b } keys $self->{running}->%*;
    }
}

# As many as may run at the same time
sub _start_some ($self, $signal) {
    while (!$$signal && $self->{waiting}->@* && $self->{running}->%* < $self->{jobs}) {
        my $job = (shift $self->{waiting}->@*)->();
        $self->_start($job) if $job && !$$signal;
    }
}

sub _start ($self, $job) {
    my $prefix = "$self->{directory}/" . $self->{count}++;
    my %run    = (job => $job, prefix => $prefix, output => "$prefix.output", report => "$prefix.report", written => 0);
    my @options;
    if ($job->{configuration}) {
        open my $out, '>', "$prefix.configuration" or die "$prefix.configuration: $!";
        print $out map { join("\t", @$_) . "\n" } $job->{configuration}->($run{report});
        close $out or die "$prefix.configuration: $!";
        push @options, "-MTest2::Mutation::Worker=$prefix.configuration";
    }
    open my $in, '<', $job->{test} or die "$job->{test}: $!";
    my $first = <$in> // '';
    push @options, $1 if $first =~ /\A#!.*\bperl\b.*\s(-[wtT]+)/;

    # A module that is not installed, such as this one, may come from PERL5LIB or -I
    my @include = map { "-I$_" } $self->{include}->@*, grep { !ref } @INC;
    # A test may start another perl, which finds the modules as with prove
    my $library = join $Config{path_sep}, (map { File::Spec->rel2abs($_) } $self->{include}->@*), $ENV{PERL5LIB} // $ENV{PERLLIB} // ();
    $run{start} = $run{since} = Time::HiRes::time();
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        local @SIG{ qw(INT TERM HUP) } = map { ($SIG{$_} // '') eq 'IGNORE' ? 'IGNORE' : 'DEFAULT' } qw(INT TERM HUP);
        open STDIN, '<', '/dev/null';
        open STDOUT, '>', $run{output};
        open STDERR, '>&', \*STDOUT;
        $ENV{PERL5LIB} = $library;
        exec $^X, @include, @options, '--', $job->{test} or POSIX::_exit(127);
    }
    $self->{running}{$pid} = \%run;
}

sub _look_at ($self, $pid) {
    my $run = $self->{running}{$pid};
    # The times are the ones of all that have ended up to now
    my (undef, undef, @before) = times;
    if (waitpid $pid, POSIX::WNOHANG) {
        my $status = $?;
        my (undef, undef, @after) = times;
        delete $self->{running}{$pid};
        $run->{job}{done}->({
            status  => $status,
            cpu     => $after[0] + $after[1] - $before[0] - $before[1],
            elapsed => Time::HiRes::time() - $run->{start},
            $run->%{ qw(output report) },
        });
        File::Path::remove_tree(glob quotemeta($run->{prefix}) . '.*');
        return;
    }
    # A mutant may have taken what the test itself waits for, such as the text in a pipe
    my $now     = -s $run->{report} or return;
    my $silence = Time::HiRes::time() - $run->{since};
    if ($now != $run->{written}) {
        $run->@{ qw(written since) } = ($now, Time::HiRes::time())
    } elsif ($silence > $self->{patience}) {
        my $longest = read_report($run->{report})->{longest} // return;
        kill KILL => $pid if $silence > $longest;
    }
}

# A test may need a moment to clean up, or not care about the signal. It is sent again before SIGKILL, as a
# test that is waiting for a mutant ends the mutant then.
sub _stop ($self, $signal) {
    my @left = keys $self->{running}->%*;
    for ([ $signal, 3 ], [ $signal, 0.2 ], [ 'KILL', 5 ]) {
        my ($name, $seconds) = @$_;
        kill $name => @left;
        for (1 .. 20 * $seconds) {
            @left = grep { !waitpid $_, POSIX::WNOHANG } @left or return;
            Time::HiRes::sleep(0.05);
        }
    }
}

1;

__END__

=encoding utf-8

=head1 NAME

Test2::Mutation::Pool - Runs several test files at the same time

=head1 DESCRIPTION

Used by L<Test2::Mutation>. Not to be used directly.

=cut
