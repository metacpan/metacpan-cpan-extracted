use strict;
use warnings;
use Test::More;
use Config;
use Fcntl qw(SEEK_SET);
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Data::Pool::Shared;

my $p = Data::Pool::Shared->new_memfd('metadata', 2, 63, meta_size => 5, align => 64);
is $p->meta_size, 5, 'metadata size accessor';
is $p->stats->{meta_size}, 5, 'metadata size statistic';
my ($a, $b) = @{ $p->alloc_n(2, 0) };
is $p->meta($a), "\0" x 5, 'metadata starts zeroed';
is $p->ptr($b) - $p->ptr($a), 128, 'stride fits both metadata and alignment';
$p->set($a, 'x' x 63);
$p->set($b, 'y' x 63);
$p->set_meta($a, "a\0bcd");
$p->set_meta($b, 'other');
$p->set_meta($a, "z\0q");
is $p->meta($a), "z\0q\0\0", 'short writes pad the previous contents with zeros';
my $pointer_format = $Config{ptrsize} == 8 ? 'Q' : 'L';
is unpack('P5', pack($pointer_format, $p->meta_ptr($a))), "z\0q\0\0", 'pointer reads shared metadata';
is $p->get($a), 'x' x 63, 'same-slot payload is intact';
is $p->get($b), 'y' x 63, 'neighboring payload is intact';
is $p->meta($b), 'other', 'each slot has distinct metadata';
eval { $p->set_meta($a, 'length') };
like $@, qr/exceeds meta_size/, 'oversize write croaks';
is $p->meta($a), "z\0q\0\0", 'oversize write leaves metadata intact';

my $pid = fork;
die "fork: $!" unless defined $pid;
if ($pid == 0) {
    my $child = Data::Pool::Shared->new_from_fd($p->memfd);
    _exit(1) unless $child->meta_size == 5 && $child->align == 64;
    _exit(2) unless $child->meta($a) eq "z\0q\0\0" && $child->get($b) eq 'y' x 63;
    $child->set_meta($a, 'child');
    _exit(0);
}
waitpid($pid, 0);
is $?, 0, 'child reads metadata and payload through its own mapping';
is $p->meta($a), 'child', 'child update is visible in the parent';

$p->free($a);
for my $method (qw(meta set_meta meta_ptr)) {
    my @args = $method eq 'set_meta' ? ('ok') : ();
    eval { $p->$method($a, @args) };
    like $@, qr/not allocated/, "$method checks allocation";
    eval { $p->$method(2, @args) };
    like $@, qr/out of range/, "$method checks the slot index";
}
is $p->try_alloc, $a, 'reuses the freed slot';
is $p->meta($a), "\0" x 5, 'reallocation clears stale metadata';

my $empty = Data::Pool::Shared->new(undef, 1, 7, meta_size => 0);
my $idx = $empty->try_alloc;
is $empty->meta($idx), '', 'metadata reads are empty when disabled';
eval { $empty->meta_ptr($idx) };
like $@, qr/no slot metadata/, 'no pointer for zero bytes of metadata';
for my $size (-1, 1.5, 2**32) {
    eval { Data::Pool::Shared->new(undef, 1, 7, meta_size => $size) };
    like $@, qr/meta_size must be/, 'invalid metadata size rejected';
}
eval { Data::Pool::Shared->new(undef, 2**32 - 1, 7, meta_size => 2**32 - 1) };
like $@, qr/layout size overflow/, 'metadata participates in the checked layout size';

{
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/metadata";
    my $typed = Data::Pool::Shared::I64->new($path, 2, meta_size => 3);
    $typed->alloc_n(2, 0);
    $typed->set(1, 91);
    $typed->set_meta(1, 'tag');
    is $typed->ptr(1) % 8, 0, 'metadata alone preserves typed alignment';
    my $reopened = Data::Pool::Shared::I64->new($path, 2);
    is $reopened->meta(1), 'tag', 'path reopen finds the recorded metadata';
    is $reopened->get(1), 91, 'path reopen finds the typed payload';
    eval { Data::Pool::Shared::I64->new($path, 2, meta_size => 0) };
    like $@, qr/geometry mismatch/, 'explicit metadata size must match on reopen';

    open my $fh, '+<:raw', $path or die "open: $!";
    sysseek($fh, 56, SEEK_SET) == 56 or die "seek: $!";
    syswrite($fh, pack('L2', 64, 0xffffffff)) == 8 or die "write: $!";
    close $fh or die "close: $!";
    is $reopened->meta_size, 3, 'attached handle keeps validated metadata size';
    is $reopened->meta(1), 'tag', 'attached handle keeps validated stride';
    $reopened->set_meta(1, 'new');
    is $typed->meta(1), 'new', 'metadata writes use cached geometry too';
    eval { Data::Pool::Shared::I64->new($path, 2) };
    like $@, qr/invalid or incompatible/, 'new attach rejects invalid geometry';
}

done_testing;
