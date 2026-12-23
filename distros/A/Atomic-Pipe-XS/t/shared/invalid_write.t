use Test2::V0;
use Atomic::Pipe;

# A write that cannot happen croaks before anything is queued, on both
# backends.

subtest 'write on a reader' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    like(dies { $r->write_message("x") }, qr/Cannot call write on a pipe reader/, "write_message croaks");
    like(dies { $r->write_burst("x") },   qr/Cannot call write on a pipe reader/, "write_burst croaks");
    like(dies { $r->write_burst("") },    qr/Cannot call write on a pipe reader/, "an empty write_burst croaks too");
    ok(!$r->pending_output, "nothing was queued");
};

subtest 'write on a closed writer' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $w->close;
    like(dies { $w->write_message("x") }, qr/Cannot call write on a pipe reader/, "write_message croaks");
    like(dies { $w->write_burst("x") },   qr/Cannot call write on a pipe reader/, "write_burst croaks");
    like(dies { $w->write_burst("") },    qr/Cannot call write on a pipe reader/, "an empty write_burst croaks too");
    ok(!$w->pending_output, "nothing was queued");
};

subtest 'write on a handle closed underneath' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    close($w->wh);
    like(dies { $w->write_message("x") }, qr/Cannot call write on a closed pipe/, "write_message croaks");
    like(dies { $w->write_burst("x") },   qr/Cannot call write on a closed pipe/, "write_burst croaks");
    like(dies { $w->write_burst("") },    qr/Cannot call write on a closed pipe/, "an empty write_burst croaks too");
    ok(!$w->pending_output, "nothing was queued");
};

subtest 'write after the reader went away' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    $r->close;
    local $SIG{PIPE} = 'IGNORE';
    like(dies { $w->write_message("x") }, qr/Disconnected pipe/, "first write finds the pipe gone");
    like(dies { $w->write_message("x") }, qr/Disconnected pipe/, "later write_message croaks");
    like(dies { $w->write_burst("x") },   qr/Disconnected pipe/, "later write_burst croaks");
    like(dies { $w->write_burst("") },    qr/Disconnected pipe/, "an empty write_burst croaks too");
    ok(!$w->pending_output, "nothing was queued");
};

subtest 'undefined message' => sub {
    my ($r, $w) = Atomic::Pipe->pair;
    my $undef = qr/write_message requires a defined message/;
    like(dies { $w->write_message() },      $undef, "no argument croaks");
    like(dies { $w->write_message(undef) }, $undef, "undef croaks");
    ok(!$w->pending_output, "nothing was queued");
};

done_testing;
