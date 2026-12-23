use Test2::V0;
use Atomic::Pipe;

package My::Text {
    use overload q{""} => sub { "snow \x{2603} man" }, fallback => 1;
}

my $latin1 = "caf\xe9";
utf8::upgrade($latin1);

my $ascii = "plain";
utf8::upgrade($ascii);

my %strings = (
    'Latin-1 stored as UTF-8' => $latin1,
    'ASCII stored as UTF-8'   => $ascii,
    'wide characters'         => "snow \x{2603} man",
    'multi-part wide'         => "\x{2603}" x Atomic::Pipe::PIPE_BUF(),
    'byte string'             => "caf\xe9",
);

# Messages come back equal to what was sent, stored the same way.
sub check_messages {
    my ($name, %params) = @_;

    subtest $name => sub {
        my ($r, $w) = Atomic::Pipe->pair(%params);

        # One process writes and reads, and the messages may not fit in the
        # pipe (Windows pipes hold very little), so the writer queues what
        # does not fit and each pass sends more.
        $w->blocking(0);
        $r->blocking(0);

        for my $label (sort keys %strings) {
            my $copy = $strings{$label};
            $w->write_message($copy);
            is(utf8::is_utf8($copy), utf8::is_utf8($strings{$label}), "$label: caller's string unchanged");
        }

        my @got;
        my $until = time + 10;
        until (@got == keys(%strings) || time > $until) {
            $w->flush;
            push @got => $params{mixed_data_mode}
                ? grep { defined } {$r->get_line_burst_or_data}->{message}
                : grep { defined } $r->read_message;
        }

        for my $label (sort keys %strings) {
            my $got  = shift @got;
            my $want = $strings{$label};
            is($got,                $want,                "$label: same string");
            is(utf8::is_utf8($got), utf8::is_utf8($want), "$label: same storage");
        }
    };
}

check_messages('plain');
check_messages('mixed mode', mixed_data_mode => 1, use_io_select => 0);

subtest stringified_object => sub {
    my $obj = bless {}, 'My::Text';
    my ($r, $w) = Atomic::Pipe->pair;
    $w->write_message($obj);
    $w->close;
    is($r->read_message, "snow \x{2603} man", "an object is sent as its string");
};

subtest bursts => sub {
    my ($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1, use_io_select => 0);

    $w->write_burst("snow \x{2603} man");
    $w->write_burst($latin1);
    $w->close;

    $r->read_blocking(1);
    is([$r->get_line_burst_or_data], [burst => "snow \xe2\x98\x83 man"], "wide characters arrive as their UTF-8 bytes");
    is([$r->get_line_burst_or_data], [burst => "caf\xc3\xa9"],           "a string stored as UTF-8 arrives as those bytes");
};

done_testing;
