use Test2::V0;

# Perl runs a deferred signal handler between two statements, and the handler
# may die there. Perl also calls DB::DB() between statements if $^P says so. So
# this test needs no signals: DB::DB() dies before the Nth statement of the
# module, for every N.
my $countdown = 0;

BEGIN {
    $^P |= 0x02;
    $DB::single = 1;
    sub DB::DB { die "interrupted\n" if caller eq 'Atomic::Pipe' && $countdown && !--$countdown }
}
use Atomic::Pipe;

skip_all "Dying in DB::DB() damages the stack before perl 5.20" if $] < 5.020;

sub part {
    my ($mixed, $pid, $id, $data, $flags) = @_;
    my $header = pack('l2L2', $pid, 0, $id, length($data) | ($flags // 0));
    return ($mixed ? Atomic::Pipe::_message_head($header) : $header) . $data;
}

for my $mixed (0, 1) {
    # Less than 512 bytes, because a pipe on Windows holds no more
    my $stream = join '' => (
        part($mixed, 111, 1, 'two '),
        part($mixed, 222, 0, 'whole'),
        part($mixed, 111, 0, 'parts', Atomic::Pipe::SIZE_CONT_FLAG()),
        part($mixed, 333, 1, 'never finished'),
        $mixed ? "a \x0E line\n" . "\x0E\x11" . pack('nN', 5, 5 ^ Atomic::Pipe::FRAME_CHECK()) . 'burst' : (),
        part($mixed, 555, 0, 'no start', Atomic::Pipe::SIZE_CONT_FLAG()),
        part($mixed, 555, 1, 'after a '),
        part($mixed, 555, 0, 'loss', Atomic::Pipe::SIZE_CONT_FLAG()),
        part($mixed, 111, 0, 'last'),
        substr(part($mixed, 444, 0, 'cut short'), 0, -1),
    );
    my @all = ('whole', 'two parts', $mixed ? ("a \x0E line\n", 'burst') : (), 'after a loss', 'last');

    my (@wrong, @lost, $finished);
    for (my $statement = 1; !$finished; $statement++) {
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => $mixed);
        syswrite($w->wh, $stream);
        $w->close;

        local $SIG{__WARN__} = sub { push @wrong => "statement $statement: warning: $_[0]" };
        my %left = map { $_ => 1 } @all;
        $countdown = $statement;
        for (1 .. 20) {
            my @got;
            eval { @got = $mixed ? $r->get_line_burst_or_data : $r->read_message; 1 } or @got = (error => $@);
            last unless @got;
            my $got = ref $got[-1] ? "Lost a message: $got[-1]->{reason} (got $got[-1]->{bytes_received} bytes)" : $got[-1];
            my $ok  = delete $left{$got} || $got =~ m/^(?:interrupted$|Lost a message)/;
            push @wrong => "statement $statement: $got" if !$ok || $got =~ m/never arrived \(got 12 bytes/;    # 'after a loss' is complete
        }
        ($finished, $countdown) = ($countdown, 0);
        push @lost => "statement $statement: " . join(', ' => sort keys %left) if keys %left > (Atomic::Pipe->BACKEND eq 'XS' ? 0 : 1);
    }

    my $mode = $mixed ? 'mixed data mode' : 'plain mode';
    is(\@wrong, [], "$mode: nothing damaged is returned, and the pipe stays usable");
    is(\@lost,  [], "$mode: no message is lost, except the one that pure Perl was taking off the buffer");
}

done_testing;
