use Test2::V0;
use Atomic::Pipe;

# A writer that dies after sending only the header of a message: the header
# of a 10-byte message, with no payload.
sub header_only { pack('l2L2', $$, 0, 0, 10) }

subtest eof_with_partial_message => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $r->blocking(0);

    $w->write_message("complete");
    syswrite($w->wh, header_only()) or die "Could not write: $!";

    is($r->read_message, "complete", "the whole message arrives");
    is($r->read_message, undef,      "the partial one is not returned");

    $w->close;
    ok(!$r->eof, "not EOF while a partial message is buffered");
    like(
        dies { $r->read_message },
        qr/Lost a message from pid $$ tid 0: the pipe closed partway through a message part \(got 0 bytes\)/,
        "reading it reports the truncation"
    );
    is($r->read_message, undef, "the next read is a clean EOF, the pipe is still usable");
    ok($r->eof, "EOF once the error is reported");
};

subtest polling_loop_reports_truncation => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $r->blocking(0);

    $w->write_message("complete");
    syswrite($w->wh, header_only()) or die "Could not write: $!";

    my @got;
    my $err = dies {
        until ($r->eof) {
            my $msg = $r->read_message;
            unless (defined $msg) {
                $w->close if $w->wh;    # the writer dies between polls
                next;
            }
            push @got => $msg;
        }
    };

    is(\@got, ["complete"], "the whole message arrived");
    like($err, qr/Lost a message from pid $$/, "the loop does not end quietly at EOF");
};

subtest debug_single_part => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $w->write_message("one part");
    $w->close;

    my $info = $r->read_message(debug => 1);
    is($info->{message}, "one part", "message");
    is($info->{parts},   [0],        "a single part is listed as part 0");
    is($info->{pid},     $$,         "pid");
};

done_testing;
