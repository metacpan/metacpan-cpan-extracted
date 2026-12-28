package Test2::Mutation::Report;
use v5.38;

use Exporter qw(import);

our @EXPORT_OK = qw(STATUSES rank_of read_report);

use constant STATUSES => ('killed', 'timeout', 'survived', 'not tried', 'not reached');

# When a mutant has several statuses, the higher one counts
sub rank_of ($status) {
    state %rank = map { (STATUSES)[ -1 - $_ ] => $_ } 0 .. (() = STATUSES) - 1;
    return $rank{$status};
}

# What each kind of line adds to the rest. A point is an operator that the test has loaded, with a number for each
# choice of what to put there.
my %add = (
    mutation => sub ($read, $point, $choice, $id, $path, $line, $column, $text, $replacement, $range = undef) {
        $read->{ids_of}{$point}[$choice] = $id;
        $read->{mutants}{$id}          //= {
            path        => $path,
            line        => $line,
            column      => $column,
            order       => $choice,
            text        => $text,
            replacement => $replacement,
            status      => 'not reached',
            (defined $range ? (range => [ $range =~ /[0-9]+/g ]) : ()),    # what needs parentheses, for changed_lines
        };
    },
    status => sub ($read, $point, $choice, $status) {
        my $id = $read->{ids_of}{$point}[$choice];
        # Several times when the test loads the file again
        my $earlier = $read->{tried}{$id};
        $read->{tried}{$id} = $status if !$earlier || rank_of($status) > rank_of($earlier);
    },
    seen => sub ($read, $point, $visits, $last_subtest, @is_different) {
        my @ids = $read->{ids_of}{$point}->@*;
        $read->{is_different}{$_} = 1 for @ids[ grep { $is_different[$_] } 0 .. $#ids ];
        my $seen = _seen_at($read, $ids[0]);
        $seen->[0] = $visits if $visits > $seen->[0];
        $seen->[1] = $last_subtest if $last_subtest < 0 || $seen->[1] >= 0 && $last_subtest > $seen->[1];
    },
    left    => sub ($read, $point, $choice) { $read->{left}{ $read->{ids_of}{$point}[$choice] } = 1 },
    blocked => sub ($read, $point, $choice) { $read->{is_blocked}{ $read->{ids_of}{$point}[$choice] } = 1 },
    reached => sub ($read, $point) {
        my $is_reached = $read->{ $read->{is_in_recorder} ? 'is_recorded' : 'is_reached' };
        $is_reached->{$_} = 1 for $read->{ids_of}{$point}->@*;
    },
    elsewhere => sub ($read, $point) { $read->{is_elsewhere}{$_} = 1 for $read->{ids_of}{$point}->@* },
    loaded    => sub ($read, $path, @) { push $read->{loaded}->@*, $path },
    error     => sub ($read, $error = undef, @) { $read->{error} //= $error },
    # What follows, up to the outcome, was in another process than the one that tries the mutants
    recorder => sub ($read, $process) { $read->@{ qw(recorder is_in_recorder) } = ($process, 1) },
    outcome  => sub ($read, @values) { $read->@{ qw(is_in_recorder outcome longest rest) } = (0, @values) },
    end      => sub ($read, @) { $read->{is_complete} = 1 },
);

# How often the operator of a mutant was reached, and the last subtest that did
sub _seen_at ($read, $id) {
    return $read->{seen}{ join ':', $read->{mutants}{$id}->@{ qw(path line column) } } //= [ 0, 0 ];
}

# What Test2::Mutation::Worker has written
sub read_report ($path) {
    my %read = (loaded => [], map { $_ => {} } qw(mutants seen left ids_of tried is_blocked is_reached is_recorded is_elsewhere is_different));
    # None when the test did not load any of the files
    if (open my $in, '<', $path) {
        local $/ = "\n";    # it is also read in the middle of a test
        while (my $line = <$in>) {
            chomp $line or last;    # not all of it is there yet
            my ($kind, @values) = split /\t/, $line;
            my $add = $add{ $kind // '' } // next;
            $add->(\%read, @values);
        }
    }
    # Nobody knows in which subtest a process of the test was there
    _seen_at(\%read, $_)->[1] = -1 for keys $read{is_elsewhere}->%*;
    # A test that ends by itself, such as with POSIX::_exit, does not tell what it has seen
    my $differs = $read{is_complete} ? $read{is_different} : { $read{is_reached}->%*, $read{is_recorded}->%* };
    # Without any mutant to try, there is only that one
    $read{is_trying}  = ($read{outcome} // '') eq 'tried';
    $read{is_reached} = { $read{is_reached}->%*, $read{is_recorded}->%* } if !$read{is_trying};
    # Without a status, it is the one of another process
    my %status = map { $_ => _status_of(\%read, $_) } grep { !$read{left}{$_} || $read{tried}{$_} } keys $read{mutants}->%*;
    return { %read{ qw(loaded mutants seen left tried error recorder outcome longest rest) }, differs => $differs, status => \%status };
}

# A mutant that is reached and not tried would have done the same, unless something was in the way, or only another
# process gets there
sub _status_of ($read, $id) {
    return $read->{tried}{$id} if $read->{tried}{$id};
    return 'not tried' if $read->{is_blocked}{$id} || $read->{is_trying} && $read->{is_different}{$id};
    return 'survived' if $read->{is_reached}{$id};
    return $read->{is_recorded}{$id} || $read->{is_elsewhere}{$id} ? 'not tried' : 'not reached';
}

1;
