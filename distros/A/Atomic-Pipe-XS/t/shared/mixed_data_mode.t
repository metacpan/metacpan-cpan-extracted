use Test2::V0;
use Atomic::Pipe;

# The first 8 bytes of a mixed data mode burst holding $size bytes of data:
# frame start, type, length and check.
sub burst_head { my ($size) = @_; "\x0E\x11" . pack('nN', $size, $size ^ Atomic::Pipe::FRAME_CHECK()) }
use Time::HiRes qw/sleep/;
BEGIN { *PIPE_BUF = Atomic::Pipe->can('PIPE_BUF') }

BEGIN {
    my $path = __FILE__;
    $path =~ s{[^/\\]+\.t$}{worker.pm};
    require "./$path";
}

BEGIN {
    my $path = __FILE__;
    $path =~ s{[^/\\]+\.t$}{select_mode.pm};
    require "./$path";
}

# Write $data as message parts straight onto the pipe, the way write_message()
# would. $before->($n) runs before part $n (from 1), and $parts stops early, so
# a test can interleave output or truncate a message with either backend.
sub write_parts {
    my ($w, $data, %params) = @_;

    my $dsize  = PIPE_BUF - 22;    # frame start, type, header, and check
    my @chunks = unpack("(a$dsize)*", $data);
    my $id     = @chunks;
    my $max    = $params{parts} // @chunks;

    for my $n (1 .. $max) {
        my $chunk = $chunks[$n - 1];
        $params{before}->($n) if $params{before};
        my $cont = $n > 1 ? 0x20000000 : 0;    # every part but the first
        my $part = Atomic::Pipe::_message_head(pack("l2L2", $$, 0, --$id, length($chunk) | $cont)) . $chunk;
        syswrite($w->wh, $part) == length($part) or die "Could not write part: $!";
    }
}

for my $use_select (io_select_modes()) {
    subtest "use_io_select=$use_select" => sub {
        subtest get_line_burst_or_data => sub {
            my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, use_io_select => $use_select);
            open(my $wh, '>&=', $w->wh) or die "Could not clone write handle: $!";
            $wh->autoflush(1);

            worker {
                print $wh "A Line\n";
                print $wh "Line start ...";
                $wh->flush();

                $w->write_burst("Interrupting cow!\n\n\n");

                print $wh "... line end\n";
                $wh->flush;

                print $wh "not terminated but EOF";
                $wh->flush;
            };

            my @got;
            while (@got != 3) {
                my ($type, $text) = $r->get_line_burst_or_data();
                if (!$type) {
                    sleep 0.2;
                    next;
                }
                push @got => [$type, $text];
            }

            is(
                shift @got,
                [line => "A Line\n"],
                "Got the first line"
            );

            is(
                shift @got,
                [burst => "Interrupting cow!\n\n\n"],
                "Got the burst between line fragments"
            );

            is(
                shift @got,
                [line => "Line start ...... line end\n"],
                "Got the interrupted line"
            );

            ok(!$r->eof, "Not EOF");

            is(
                [$r->get_line_burst_or_data()],
                [],
                "No Data"
            );

            ok(!$r->eof, "Not EOF");

            # Get to EOF
            $w->close;
            close($wh);
            cleanup();

            ok(!$r->eof, "Not EOF");

            is(
                [$r->get_line_burst_or_data()],
                [line => "not terminated but EOF"],
                "Got unterminated line"
            );

            ok($r->eof, "EOF");

            is(
                [$r->get_line_burst_or_data()],
                [],
                "No Data"
            );

            ok($r->eof, "EOF");

            ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, use_io_select => $use_select);
            open($wh, '>&=', $w->wh) or die "Could not clone write handle: $!";
            $wh->autoflush(1);

            worker {
                print $wh "A Line\n";
                $wh->flush();

                write_parts($w, "aa" x PIPE_BUF, before => sub { print $wh "Line start ..." if $_[0] == 2 });

                print $wh "... line end\n";

                print $wh "not terminated but EOF";
                $wh->flush;
            };

            @got = ();
            while (@got != 3) {
                my ($type, $text) = $r->get_line_burst_or_data();
                if (!$type) {
                    sleep 0.2;
                    next;
                }
                push @got => [$type, $text];
            }

            is(
                shift @got,
                [line => "A Line\n"],
                "Got the first line"
            );

            is(
                shift @got,
                [message => ("aa" x PIPE_BUF)],
                "Got the message between line fragments"
            );

            is(
                shift @got,
                [line => "Line start ...... line end\n"],
                "Got the interrupted line"
            );

            ok(!$r->eof, "Not EOF");

            is(
                [$r->get_line_burst_or_data()],
                [],
                "No Data"
            );

            ok(!$r->eof, "Not EOF");

            # Get to EOF
            $w->close;
            close($wh);
            cleanup();

            ok(!$r->eof, "Not EOF");

            is(
                [$r->get_line_burst_or_data()],
                [line => "not terminated but EOF"],
                "Got unterminated line"
            );

            ok($r->eof, "EOF");

            is(
                [$r->get_line_burst_or_data()],
                [],
                "No Data"
            );

            ok($r->eof, "EOF");
        };

        subtest incomplete_burst => sub {
            my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, use_io_select => $use_select);
            open(my $wh, '>&=', $w->wh) or die "Could not clone write handle: $!";
            $wh->autoflush(1);

            worker {
                print $wh burst_head(100), "xxxxx";
                $wh->flush();
            };
            close($wh);
            $w->close;
            cleanup();

            ok(!$r->eof, "Not EOF");

            is(
                [$r->get_line_burst_or_data],
                [error => hash { field reason => 'the pipe closed partway through a burst'; field partial => 'xxxxx'; etc }],
                "Incomplete burst data is an error"
            );

            ok($r->eof, "EOF once the error is reported");
        };

        subtest incomplete_message => sub {
            my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, use_io_select => $use_select);

            worker { write_parts($w, "AA" x PIPE_BUF, parts => 1) };
            $w->close;
            cleanup();

            ok(!$r->eof, "Not EOF");

            my ($type, $info) = $r->get_line_burst_or_data;
            is($type, 'error', "the lost message is reported as an error");
            like(
                $info,
                {
                    tid            => 0,
                    reason         => 'the pipe closed before the message finished',
                    parts_expected => 3,
                    parts_received => 1,
                    bytes_received => PIPE_BUF - 22,
                    partial        => 'A' x (PIPE_BUF - 22),
                },
                "the error says what was lost"
            );
            ok($info->{pid}, "the error names the writer's pid");

            ok($r->eof, "EOF once the error is reported");
            is([$r->get_line_burst_or_data], [], "nothing more to read");
        };
    };
}

done_testing;
