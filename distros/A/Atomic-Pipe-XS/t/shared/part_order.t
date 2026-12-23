use Test2::V0;
use Atomic::Pipe;

# The reader checks that a message's part ids count down by one, so a part
# that is missing or came twice costs that message instead of corrupting it.
# Raw parts are written straight onto the pipe so both backends see the same
# bytes.

use constant CONT => 0x20000000;

sub part {
    my ($id, $data, %flags) = @_;
    return pack('l2L2', 111, 0, $id, length($data) | ($flags{cont} ? CONT : 0)) . $data;
}

sub send_raw {
    my ($w, @parts) = @_;
    for my $p (@parts) { syswrite($w->wh, $p) == length($p) or die "Could not write: $!" }
}

sub lost { my ($r) = @_; my $err = dies { $r->read_message }; return $err // 'no error' }

subtest 'a missing middle part' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    send_raw($w, part(2, "aa"), part(0, "cc", cont => 1), part(0, "next"));
    $w->close;

    like(lost($r), qr/a part of the message is missing or repeated \(got 1 of 3 parts\)/, "the broken message is reported");
    like(lost($r), qr/the first part never arrived/, "and so is the part after the gap");
    is($r->read_message, "next", "the next message arrives");
    is($r->read_message, undef, "then a clean EOF");
};

subtest 'a repeated part' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    send_raw($w, part(2, "aa"), part(1, "bb", cont => 1), part(1, "bb", cont => 1), part(0, "cc", cont => 1));
    $w->close;

    like(lost($r), qr/a part of the message is missing or repeated \(got 2 of 3 parts\)/, "the message is reported, not returned as aabbbbcc");
    like(lost($r), qr/the first part never arrived/, "and so are the parts after the repeat");
    is($r->read_message, undef, "then a clean EOF");
};

subtest 'a continuation cut off at EOF is one lost message' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    send_raw($w, part(1, "abc"), substr(part(0, "def", cont => 1), 0, -1));
    $w->close;

    like(lost($r), qr/^Lost a message from pid 111 tid 0: the pipe closed partway through a message part \(got 1 of 2 parts\)/, "reported once");
    is($r->read_message, undef, "then a clean EOF");
};

subtest 'a new first part cut off at EOF is reported on its own' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    send_raw($w, part(1, "abc"), substr(part(0, "new"), 0, -1));
    $w->close;

    my @errs = (lost($r), lost($r));
    is(
        [sort @errs],
        [
            match(qr/the pipe closed before the message finished \(got 1 of 2 parts\)/),
            match(qr/the pipe closed partway through a message part \(got 2 bytes\)/),
        ],
        "the cut-off part is not added to the unfinished message",
    ) or diag(join "\n" => @errs);
    is($r->read_message, undef, "then a clean EOF");
};

done_testing;
