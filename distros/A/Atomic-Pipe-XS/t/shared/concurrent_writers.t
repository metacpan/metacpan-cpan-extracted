use Test2::V0;
use Atomic::Pipe;
BEGIN { *PIPE_BUF = Atomic::Pipe->can('PIPE_BUF') }

BEGIN {
    my $path = __FILE__;
    $path =~ s{[^/\\]+\.t$}{worker.pm};
    require "./$path";
}

# Several writers share one pipe and send at the same time. Every message,
# including ones split into many parts, and every burst must reach the reader
# whole, and each writer's items must arrive in the order it sent them.
my $WRITERS = 4;
my $COUNT   = 60;

# Deterministic content, so the reader can check every byte. Some messages
# fit in one part, some need several, and some are character strings.
sub message_for {
    my ($writer, $seq) = @_;
    my $head = "m$writer:$seq:";
    return $head . ("$writer-$seq|" x 3)            if $seq % 3 == 0;
    return $head . ("\x{2603}$writer" x PIPE_BUF()) if $seq % 3 == 1;
    return $head . ("$writer.$seq;" x int(PIPE_BUF() * 2 / 5));
}

sub burst_for {
    my ($writer, $seq) = @_;
    return "b$writer:$seq:" . ("$writer" x 200);
}

sub run_case {
    my (%params)  = @_;
    my $mixed     = delete $params{mixed};
    my $read_size = delete $params{read_size};

    my ($r, $w) = Atomic::Pipe->pair($mixed ? (mixed_data_mode => 1) : ());
    $r->read_size($read_size) if $read_size;

    for my $writer (1 .. $WRITERS) {
        worker {
            $r->close;
            open(my $lines, '>&', $w->wh) or die "Could not dup the write handle: $!";
            $lines->autoflush(1);

            for my $seq (1 .. $COUNT) {
                $w->write_message(message_for($writer, $seq));
                next unless $mixed;

                $w->write_burst(burst_for($writer, $seq));
                print $lines "noise from $writer at $seq\n";
            }
            $w->close;
        };
    }
    $w->close;
    $r->read_blocking(1);

    my (%next_msg, %next_burst, @bad);
    my ($messages, $bursts) = (0, 0);
    while (1) {
        my ($type, $data);
        if ($mixed) {
            ($type, $data) = $r->get_line_burst_or_data;
            last unless $type || !$r->eof;
            next unless $type;
        }
        else {
            $data = $r->read_message;
            last unless defined $data;
            $type = 'message';
        }

        if ($type eq 'message') {
            my ($writer, $seq) = $data =~ m/^m(\d+):(\d+):/ or do { push @bad => "unknown message"; next };
            push @bad => "message $writer:$seq damaged"      unless $data eq message_for($writer, $seq);
            push @bad => "message $writer:$seq out of order" unless $seq == ($next_msg{$writer} //= 1);
            $next_msg{$writer} = $seq + 1;
            $messages++;
        }
        elsif ($type eq 'burst') {
            my ($writer, $seq) = $data =~ m/^b(\d+):(\d+):/ or do { push @bad => "unknown burst"; next };
            push @bad => "burst $writer:$seq damaged"      unless $data eq burst_for($writer, $seq);
            push @bad => "burst $writer:$seq out of order" unless $seq == ($next_burst{$writer} //= 1);
            $next_burst{$writer} = $seq + 1;
            $bursts++;
        }
    }
    cleanup();

    is(\@bad,     [],                             "no damaged or reordered items");
    is($messages, $WRITERS * $COUNT,              "every message arrived");
    is($bursts,   $mixed ? $WRITERS * $COUNT : 0, "every burst arrived");
}

for my $mixed (0, 1) {
    for my $read_size (undef, 97) {
        my $name = ($mixed ? 'mixed' : 'plain') . ', read_size ' . ($read_size // 'default');
        subtest $name => sub { run_case(mixed => $mixed, read_size => $read_size) };
    }
}

done_testing;
