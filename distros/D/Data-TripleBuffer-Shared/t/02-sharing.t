use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Fcntl qw(O_RDWR);
use POSIX qw(dup close _exit);
use IO::Select;
use Data::TripleBuffer::Shared;

my $class = 'Data::TripleBuffer::Shared';
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/frames";
my $file = $class->new($path, 'u32', [2], slots => 4, keep => 2, mode => 0640);
is $file->path, $path, 'file path';
is((stat $path)[2] & 0777, 0640, 'requested file mode');
is $file->fileno, -1, 'no eventfd until requested';
ok !$file->notify, 'notify without an eventfd returns false';
is $file->eventfd_consume, undef, 'no eventfd to consume';
my $efd = $file->eventfd;
is $file->eventfd, $efd, 'eventfd creation is idempotent';
is $file->fileno, $efd, 'fileno exposes eventfd';

pipe(my $ready_r, my $ready_w) or die "pipe: $!";
pipe(my $go_r, my $go_w) or die "pipe: $!";
my $pid = fork // die "fork: $!";
if (!$pid) {
    alarm 8;
    CORE::close($ready_r);
    CORE::close($go_w);
    my $ok = eval {
        my $writer = $class->new($path, 'u32', [2], slots => 4, keep => 2);
        my $notify = dup $efd;
        die "dup: $!" unless $notify >= 0;
        $writer->eventfd_set($notify);
        my $claim = $writer->writer_slot;
        die 'no claim' unless defined $claim;
        $writer->write($claim, pack('L*', 123, 456));
        syswrite($ready_w, 'W') == 1 or die "ready: $!";
        sysread($go_r, my $go, 1) == 1 or die "go: $!";
        $writer->publish($claim, 10.25) == 1 or die 'wrong sequence';
        syswrite($ready_w, 'P') == 1 or die "published: $!";
        sysread($go_r, $go, 1) == 1 or die "go: $!";
        $writer->notify or die "notify: $!";
        1;
    };
    warn $@ unless $ok;
    _exit($ok ? 0 : 1);
}
CORE::close($ready_w);
CORE::close($go_r);
is read_byte($ready_r), 'W', 'separately reopened writer filled a claim';
is_deeply [$file->acquire_latest], [], 'parent cannot acquire a frame before commit';
is $file->writer_slot, undef, 'competing process cannot take a second claim';
syswrite($go_w, 'G') == 1 or die "go: $!";
is $file->wait_for_publish(0, 2), 1, 'publish wait observes child commit';
is read_byte($ready_r), 'P', 'child finished publishing';
is $file->eventfd_consume, undef, 'default publish does not notify';
my ($slot, $seq, $ts) = $file->acquire_latest;
is_deeply [$seq, $ts], [1, 10.25], 'metadata arrived intact';
is_deeply [unpack 'L*', $file->read($slot)], [123, 456], 'reopened mapping shares payload';
$file->release($slot);
syswrite($go_w, 'N') == 1 or die "go: $!";
open my $watch, '<&', $efd or die "dup eventfd: $!";
ok scalar(IO::Select->new($watch)->can_read(2)), 'eventfd can drive an event loop';
is $file->eventfd_consume, 1, 'explicit child notification';
is $file->eventfd_consume, undef, 'eventfd was drained';
waitpid($pid, 0);
is $?, 0, 'path writer exited successfully';

$file->sync;
my $reopened = $class->new($path, 'u32', [2], slots => 4, keep => 2);
is $reopened->seq, 1, 'path reopen keeps the sequence';

my $partial_path = "$dir/partial";
open my $partial, '+>', $partial_path or die "open partial file: $!";
truncate($partial, -s $path) or die "size partial file: $!";
my $partial_header = pack('L4', 0, 1, 6, 1);
syswrite($partial, $partial_header) == length($partial_header) or die "write partial header: $!";
eval { $class->new_from_fd(fileno $partial) };
like $@, qr/invalid triple buffer file/, 'fd attach rejects an uncommitted header';
my $recovered = $class->new($partial_path, 'u32', [2], slots => 4, keep => 2);
is_deeply [$recovered->dtype, $recovered->shape, $recovered->seq], ['u32', 2, 0],
    'path constructor reinitializes a partial header with zero magic';
my $recovered_slot = $recovered->writer_slot;
$recovered->write($recovered_slot, pack('L*', 9, 7));
is $recovered->publish($recovered_slot, 1), 1, 'reinitialized buffer accepts a publication';
my $recovered_attach = $class->new_from_fd(fileno $partial);
my ($recovered_pin) = $recovered_attach->acquire_latest;
is_deeply [unpack('L*', $recovered_attach->read($recovered_pin))], [9, 7],
    'publication survives attachment after reinitialization';
$recovered_attach->release($recovered_pin);

eval { $class->new($path, 'u32', [1, 2], slots => 4, keep => 2) };
like $@, qr/geometry mismatch/, 'reattach rejects incompatible shape with same byte size';
open my $ro, '<', $path or die "open read-only file: $!";
eval { $class->new_from_fd(fileno $ro) };
like $@, qr/mmap/, 'reader pinning requires a writable mapping';

sysopen my $peer, $path, O_RDWR or die "open shared file: $!";
my $layout = pack('L4', 99, 99, 99, 99);
sysseek($peer, 8, 0) == 8 && syswrite($peer, $layout) == length($layout)
    or die "change peer geometry: $!";
eval { $class->new_from_fd(fileno $peer) };
like $@, qr/invalid dtype or shape/, 'attach validates copied header geometry';
is_deeply [$reopened->shape], [2], 'attached shape is cached';
is $reopened->slots, 4, 'attached slot bound is cached';
is $reopened->dtype, 'u32', 'attached dtype is cached';
is $reopened->frame_bytes, 8, 'attached byte length is cached';
($slot) = $reopened->acquire_latest;
is_deeply [unpack 'L*', $reopened->read($slot)], [123, 456], 'payload address uses trusted geometry';
$reopened->release($slot);
$file->unlink;
ok !-e $path, 'object unlink removes the path';
is $reopened->seq, 1, 'existing mapping survives unlink';
$class->unlink($path);
eval { $class->new_from_fd(2147483647) };
like $@, qr/fstat/, 'bad backing fd fails cleanly';

my $mem = $class->new_memfd('frames', 'i16', [8], notify => 1);
ok $mem->memfd >= 0, 'memfd backing descriptor';
my $fd = dup($mem->memfd);
ok $fd >= 0, 'duplicate backing descriptor';
my $attached = $class->new_from_fd($fd);
isnt $attached->memfd, $fd, 'attachment owns its own descriptor';
ok close($fd), 'caller still owns supplied descriptor';
is_deeply [$attached->dtype, $attached->shape], ['i16', 8], 'memfd geometry restored';

my $auto_fd = $mem->eventfd;
my $passed = dup $auto_fd;
$attached->eventfd_set($passed);
is $attached->fileno, $passed, 'descriptor ownership transferred';
pipe(my $blocking, my $blocking_w) or die "pipe: $!";
eval { $attached->eventfd_set(fileno $blocking) };
like $@, qr/nonblocking eventfd/, 'reject blocking descriptor';
is $attached->fileno, $passed, 'failed replacement preserves the eventfd';
{
    package CountFetch;
    sub TIESCALAR { bless { value => $_[1], fetches => 0 }, $_[0] }
    sub FETCH { $_[0]{fetches}++; $_[0]{value} }
}
{
    my $adopter = $class->new(undef, 'u8', [1]);
    tie my $tied_fd, 'CountFetch', dup($auto_fd);
    $adopter->eventfd_set($tied_fd);
    is tied($tied_fd)->{fetches}, 1, 'eventfd_set fetches a tied descriptor once';
    is $adopter->fileno, tied($tied_fd)->{value}, 'tied descriptor adopted';
}

$pid = fork // die "fork: $!";
if (!$pid) {
    my $ok = eval {
        for my $n (1 .. 2) {
            my $claim = $mem->writer_slot;
            die 'no claim' unless defined $claim;
            $mem->write($claim, pack('s*', ($n) x 8));
            $mem->publish($claim, $n * 0.25) == $n or die 'incorrect sequence';
        }
        1;
    };
    warn $@ unless $ok;
    _exit($ok ? 0 : 1);
}
is $attached->wait_for_publish(0, 2) > 0, 1, 'memfd attachment wakes across fork';
waitpid($pid, 0);
is $?, 0, 'memfd writer exited successfully';
is $attached->eventfd_consume, 2, 'automatic cross-process notifications coalesce';
is $attached->eventfd_consume, undef, 'coalesced notifications were consumed';
($slot, $seq, $ts) = $attached->acquire_latest;
is_deeply [$seq, $ts, unpack('s*', $attached->read($slot))],
          [2, 0.5, (2) x 8], 'memfd attachment sees latest committed frame';
$attached->release($slot);
$attached->eventfd_set(-1);
is $attached->fileno, -1, 'clear eventfd';
ok !defined(close($passed)), 'clear closes the owned descriptor';
ok $mem->notify, 'original descriptor is independent of duplicate';
is $mem->eventfd_consume, 1, 'original eventfd remains usable';

done_testing;

sub read_byte {
    my ($fh) = @_;
    die 'timed out waiting for child' unless IO::Select->new($fh)->can_read(3);
    sysread($fh, my $buf, 1) == 1 or die "child pipe closed: $!";
    return $buf;
}
