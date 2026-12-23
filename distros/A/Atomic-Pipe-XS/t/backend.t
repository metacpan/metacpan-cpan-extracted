use Test2::V0;
use Atomic::Pipe;

# The shared tests only cover the XS code if Atomic::Pipe actually loaded it.
is(Atomic::Pipe->BACKEND, 'XS', 'Atomic::Pipe uses the XS backend');

subtest interop => sub {
    my @messages = ('x', 'a' x 100, join('', map { chr($_ % 256) } 1 .. 20_000));

    # One process writes and reads, and the messages may not fit in the pipe
    # (some systems hold only 16 KB), so the writer queues what does not fit
    # and flush() sends more while the reader waits.
    my ($r, $w) = Atomic::Pipe->pair;
    $w->blocking(0);
    $r->blocking(0);
    {
        # _pp_write_message() calls flush(), which is the XS one unless replaced.
        no warnings 'redefine';
        local *Atomic::Pipe::flush = Atomic::Pipe->can('_pp_flush');
        $w->_pp_write_message($_) for @messages;
    }
    $w->write_message($_) for @messages;

    for my $round (qw/pp xs/) {
        for my $msg (@messages) {
            my $got;
            my $until = time + 10;
            until (defined($got) || time > $until) {
                $w->flush;
                $got = $round eq 'pp' ? $r->read_message : $r->_pp_read_message;
            }
            is($got, $msg, "$round writer, other reader, " . length($msg) . " bytes");
        }
    }
};

subtest same_mixed_bytes => sub {
    # Both backends must put the same frames, check included, on the pipe.
    my $wire = sub {
        my ($method, @args) = @_;
        my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
        $w->write_blocking(0);
        $r->rh->blocking(0);

        # Read as the writer goes, since a small pipe cannot hold a long
        # message.
        my ($bytes, $buf) = ('', '');
        {
            no warnings 'redefine';
            local *Atomic::Pipe::flush = Atomic::Pipe->can('_pp_flush') if $method =~ m/^_pp_/;
            $w->$method(@args);
            while (1) {
                $bytes .= $buf while sysread($r->rh, $buf, 65536);
                last unless $w->pending_output;
                $w->flush;
            }
        }
        $w->close;
        return $bytes;
    };

    for my $data ('', 'x', "caf\x{e9} \x{263A}", 'y' x 9000) {
        is($wire->(_pp_write_message => $data), $wire->(write_message => $data), length($data) . "-character message");
        my $burst = substr($data, 0, 100);
        is($wire->(_pp_write_burst => $burst), $wire->(write_burst => $burst), length($burst) . "-character burst");
    }
};

done_testing;
