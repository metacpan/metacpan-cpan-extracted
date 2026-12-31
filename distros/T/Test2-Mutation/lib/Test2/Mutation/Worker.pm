package Test2::Mutation::Worker;
use v5.38;

use B::SourceMap;
use Test2::Mutation::Mutators qw(mutations_of range_of);
use Test2::Mutation::Report qw(read_report);
require XSLoader;

XSLoader::load('Test2::Mutation');

my %files;     # what "require" is given => the paths that it may be
my %lines;     # the ones to change of each path, when it is not all of them
my %known;     # the mutations that an earlier test file has noticed
my %number;    # of the mutations, when several processes try them at the same time
my %seen;      # how often each operator is reached without mutations, and the last subtest that does
my @places;    # of the points, for %seen
my $report;
my ($timeout, $patience) = (0, 0);
my $quick;    # how long the rest of the test may take, to try the mutants now
my $most;     # and how long all of them, if each needs the rest of the test
my $is_leaving = 0;
my $mutant     = 0;    # its process

# What each line of the configuration sets
my (@times, $is_recording);
my %configure = (
    file     => sub ($name, $path) { push $files{$name}->@*, $path },
    lines    => sub ($path, @numbers) { $lines{$path} = { map { $_ => 1 } @numbers } },
    known    => sub ($id) { $known{$id} = 1 },
    seen     => sub ($place, @values) { $seen{$place} = \@values },
    report   => sub ($path) { $report = $path },
    timeout  => sub ($seconds) { $timeout = $seconds },
    patience => sub ($seconds) { $patience = $seconds },
    number   => sub ($number, $id) { $number{$id} = $number },
    share    => sub (@values) { _share(@values) },
    # One of these. The last one tells how long the test takes without mutations.
    record => sub () { $is_recording = 1 },
    split  => sub (@values) { $is_recording = 1; ($quick, $most) = @values },
    times  => sub (@values) { @times = @values },
);

# perl -MTest2::Mutation::Worker=CONFIGURATION test.t
sub import ($class, @parts) {
    return if !@parts;
    my $configuration = join ',', @parts;    # perl splits it there
    open my $in, '<', $configuration or die "$configuration: $!";
    while (my $line = <$in>) {
        chomp $line;
        my ($key, @values) = split /\t/, $line;
        $configure{$key}->(@values);
    }
    close $in;
    _setup($report, $is_recording // 0, defined $quick ? 1000 * $patience : 0);
    _start_trying(@times) if @times;
    _watch_subtests() if $INC{'Test2/API.pm'};
    _watch_require();
}

# With the seconds of the CPU and of the clock that the test takes without mutations
sub _start_trying ($seconds, $elapsed) {
    my $cpu     = 0.3 + 3 * $seconds;
    my $longest = $timeout + $cpu;
    _set_limits(1000 * $cpu, 1000 * $longest);
    # Between two lines of the report, the test itself may go on for a while, too
    _report('outcome', 'tried', $longest + 3 * $elapsed + $patience);
}

sub _report (@values) {
    open my $out, '>>', $report or die "$report: $!";
    say $out join "\t", @values;
    close $out or die "$report: $!";
}

# The test loads the modules itself, when it wants to, so that nothing changes for it
sub _watch_require () {
    my $previous  = ${^HOOK}{require__before};
    my $recording = 0;
    # When the hook returns no code, perl leaves the name of the file in the list that "require" returns. Perl 5.38 also
    # leaves the code there.
    my $nothing = sub { };
    ${^HOOK}{require__before} = sub {
        my $after = $previous ? $previous->($_[0]) : undef;
        no warnings 'experimental::builtin';    # with Perl 5.38
        $after = $nothing if (builtin::reftype($after) // '') ne 'CODE';
        my $name = $_[0];
        return $after if exists $INC{$name};
        if ($name eq 'Test2/API.pm') {
            my $next = $after;
            $after = sub {
                ($mutant ? _watch_failures() : _watch_subtests()) if $INC{$name};
                $next->(@_);
            };
        }
        return $after if $recording || $mutant;
        # Also "./lib/Price.pm"
        return $after if !grep { $name eq $_ || $name =~ m{/\Q$_\E\z} } keys %files;

        $recording = 1;
        my $from = _collect();
        B::SourceMap->start(keys %files);
        return sub {
            my @addresses = _collected($from);
            my $operators = B::SourceMap->stop;
            $recording = 0;
            _aim_all($from, \@addresses, $operators);
            $after->(@_);
        };
    };
}

# Counts the subtests of the test file itself
sub _watch_subtests () {
    my $watched = 0;
    Test2::API::test2_add_callback_pre_subtest(sub {
        my ($hub, @others) = Test2::API::test2_stack()->all;
        return if !$hub || @others;
        $hub->listen(\&_on_event) if $watched != $hub;
        $watched = $hub;
        _end(1) if _is_over() && $mutant == $$;
        _enter_subtest();
    });
}

sub _on_event ($hub, $event, @) {
    # Its name comes first. Any other event for the first hub means that the subtest has ended. A mutant goes
    # on to the next one, as an exception may still follow. After an "exit" in a subtest they come from the end of
    # Test2, and the END below decides.
    return if $event->isa('Test2::Event::Note') || $event->causes_fail || ${^GLOBAL_PHASE} eq 'END';
    _end(1) if _is_over() && $mutant == $$;
    _leave_subtest();
}

# The path to report for a file that was loaded. Another module of the same name, such as a mock in
# t/lib, is none of ours. The one in blib is a copy.
sub _path_of ($loaded) {
    state %found;
    return $found{$loaded} //= do {
        my @paths = map { $files{$_}->@* } grep { $loaded eq $_ || $loaded =~ m{/\Q$_\E\z} } sort keys %files;
        my ($path) = ((grep { _inode($loaded) eq _inode($_) } @paths), (grep { _content($loaded) eq _content($_) } @paths));
        $path // '';
    };
}

sub _is_to_change ($path, $line) { return length $path && (!$lines{$path} || $lines{$path}{$line}) }

sub _inode ($path) { return join ':', (stat $path)[ 0, 1 ] }

sub _content ($path) {
    open my $in, '<:raw', $path or return '';
    local $/;
    return <$in> // '';
}

sub _aim_all ($from, $addresses, $operators) {
    my %operator_at = map { $_->{address} => $_ } grep { !$_->{unknown} && _is_to_change(_path_of($_->{file}), $_->{line}) } @$operators;

    my %operands;
    push $operands{ $operators->[ $_->{parent} ] }->@*, $_ for grep { defined $_->{parent} } @$operators;

    open my $out, '>>', $report or die "$report: $!";
    say $out "loaded\t$_" for grep { length } map { _path_of($_) } grep { defined && !ref } values %INC;
    # From the last one, as the ops of one that is gone may have had the same address
    for my $index (reverse 0 .. $#$addresses) {
        my $operator = delete $operator_at{ $addresses->[$index] } // next;
        my $parent   = defined $operator->{parent} ? $operators->[ $operator->{parent} ] : undef;
        _aim_at($from + $index, $out, $operator, $parent, ($operands{$operator} // [])->@*);
    }
    close $out or die "$report: $!";
}

# The mutations of one operator. The point is the number of its op.
sub _aim_at ($point, $out, $operator, @others) {
    my $path  = _path_of($operator->{file});
    my $place = join ':', $path, $operator->@{ qw(line column) };
    my $range = range_of($operator, @others);
    my (@names, @ids);
    for my $mutation (mutations_of($operator)) {
        my $id = "$place:$mutation->{text}";
        say $out join "\t", 'mutation', "$$.$point", scalar @names, $id, $path, $operator->@{ qw(line column text) }, $mutation->{text}, $range ? join(',', @$range) || '-' : ();
        push @names, $known{$id} ? '' : $mutation->{op};
        push @ids, $id;
    }
    return if !@names;
    _aim($point, @names);
    for my $choice (0 .. $#names) {
        _number($point, $choice, $_) for $number{ $ids[$choice] } // ()
    }
    $places[$point] = $place;
    _expect($point, $seen{$place}->@*) if $seen{$place};
}

# ---- Around the first mutant ----

# In the child, which goes on without mutations. It ends as the test does.
sub _in_recorder (@) {
    _report('recorder', $$);
    _copy_ipc();
}

# In the parent, once that has ended. Returns whether to go on, with mutants. The seconds are the ones that the
# rest of the test has taken, or less than 0 when it has failed.
sub _is_worth_it ($rest, $elapsed) {
    my $result     = read_report($report);
    my $has_failed = $rest < 0      || $result->{error};
    my $is_long    = $rest > $quick || defined $most && $rest * $result->{differs}->%* > $most;
    if ($has_failed || $is_long) {
        # What the test does at its end may not take long now
        _report('outcome', $has_failed ? 'failed' : 'later', $patience, $rest);
        $is_leaving = 1;
        return 0;
    }
    my $seconds = 0;
    $seconds += $_ for times;
    _start_trying($seconds, $elapsed);
    %seen = $result->{seen}->%*;
    _expect($_, ($seen{ $places[$_] // '' } // [ -1, -1 ])->@*) for 0 .. $#places;
    return 1;
}

# ---- In a mutant ----

sub _in_mutant (@) {
    $mutant = $$;
    _watch_failures() if $INC{'Test2/API.pm'};
}

# The first failure is enough, also in a process that the mutant starts. Test2 makes the first hub for the first
# assertion, which may be the one that calls the changed code.
sub _watch_failures () {
    _copy_ipc();
    my $is_watched = 0;
    my $watch      = sub (@) {
        return if $is_watched;
        for my $hub (Test2::API::test2_stack()->all) {
            last if $hub->isa('Test2::Hub::Interceptor');    # nor does the test mind what fails in there
            $hub->listen(sub ($hub, $event, @) { _end(0) if $event->causes_fail }, inherit => 1);
            $is_watched = 1;
        }
    };
    $watch->();
    Test2::API::test2_add_callback_context_init($watch) if !$is_watched;
}

# The processes of a test tell each other what has happened through a directory. The parent still needs its
# files. The copy is removed with the report.
sub _copy_ipc () {
    return if !$INC{'Test2/API.pm'};
    _copy_ipc_files($_) for values %{ { map { $_ => $_ } grep { defined } map { $_->ipc } Test2::API::test2_stack()->all } };
}

sub _copy_ipc_files ($driver) {
    return if !$driver->isa('Test2::IPC::Driver::Files');
    state $count = 0;
    my $copy     = "$report.ipc-$$-" . $count++;
    mkdir $copy or die "$copy: $!";
    for my $path (glob quotemeta($driver->tempdir) . '/*') {
        open my $out, '>:raw', $copy . $path =~ s{.*(?=/)}{}sr or die "$copy: $!";
        print $out _content($path);
        close $out or die "$copy: $!";
    }
    $driver->{tempdir} = $copy;
}

# This one runs after those of the test, since it was compiled before
END {
    if ($mutant) {
        return if $mutant != $$;    # what it starts may end when it wants to
        # Test2 has just set the exit status. It does not mind a test that ends before its plan, as long as
        # none has failed. Without a hub it has ended before the first test.
        my ($hub) = $INC{'Test2/API.pm'} ? Test2::API::test2_stack()->all : ();
        my $plan        = $hub && $hub->plan;
        my $is_complete = $hub && $hub->no_ending || defined $plan && ($plan !~ /\A[0-9]+\z/ || $plan == $hub->count);
        _end(!$? && $is_complete);
    } elsif (defined $report && _is_parent() && -e $report && !$is_leaving) {
        if (!$INC{'Test2/API.pm'} || !Test2::API::test2_stack()->all) {
            _report('error', 'it does not use Test2 or Test::More, so its failures cannot be seen');
        } elsif (_is_recording()) {
            _record()
        }
    }
}

1;

__END__

=encoding utf-8

=head1 NAME

Test2::Mutation::Worker - Runs one test file with mutations

=head1 DESCRIPTION

Loaded by L<Test2::Mutation> in the process of each test file. Not to be used directly.

=cut
