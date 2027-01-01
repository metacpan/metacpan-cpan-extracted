use Test2::V0;
use Config;

BEGIN { skip_all "Needs a perl with threads" unless $Config{useithreads} }
use threads;
use Atomic::Pipe;

# Threads share a process id, so a message also has the id of its thread, and
# queued output belongs to the thread that queued it.
my ($r, $w) = Atomic::Pipe->pair;
$w->write_blocking(0);
$r->read_blocking(0);

$w->write_message('hello');
is($r->read_message(debug => 1)->{tid}, 0, 'a message has the id of its thread');

my $thread = threads->create(sub { $w->write_message('hello') });
my $tid    = $thread->tid;
$thread->join;
is(
    $r->read_message(debug => 1),
    {message => 'hello', parts => [0], pid => $$, tid => $tid},
    'also in a second thread'
);

my $n = 0;
$w->write_message($n++) until $w->pending_output;    # only the last one is queued
my @got;
my $read = sub {
    while (defined(my $msg = $r->read_message)) { push @got => $msg }
};
$read->();                                           # makes room
threads->create(sub { $w->write_message('from the thread') })->join;
$w->flush;
$read->();
is(\@got, [0 .. $n - 2, 'from the thread', $n - 1], 'a new thread does not send the output that it inherited');

done_testing;
