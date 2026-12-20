use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX ();
use Data::Buffer::Shared;

my @cases = (
    [I8 => -120], [U8 => 250], [I16 => -30_000], [U16 => 60_000],
    [I32 => -2_000_000_000], [U32 => 4_000_000_000],
    [I64 => -9_000_000_000_000_000_000], [U64 => unpack('Q', "\xff" x 8)],
    [F32 => 1.25], [F64 => -2.125],
);
for my $case (@cases) {
    my ($type, $value) = @$case;
    my $buf = "Data::Buffer::Shared::$type"->new_anon(2);
    ok($buf->store_release(1, $value), "$type release store succeeds");
    is($buf->get(1), $value, "$type get sees release store");
    $buf->set(0, $value);
    is($buf->load_acquire(0), $value, "$type acquire load sees set");
    is($buf->load_acquire(2), undef, "$type acquire load rejects out-of-bounds index");
    ok(!$buf->store_release(2, 0), "$type release store rejects out-of-bounds index");
}

my $str = Data::Buffer::Shared::Str->new_anon(1, 4);
ok(!$str->can('load_acquire') && !$str->can('store_release'), 'ordered methods are numeric only');

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/control";
my $control = Data::Buffer::Shared::I64->new($path, 3);
local $SIG{ALRM} = sub { die "publication handshake timed out\n" };
my $pid = fork();
defined $pid or die "fork: $!";
if (!$pid) {
    my $ok = eval {
        alarm 5;
        my $peer = Data::Buffer::Shared::I64->new($path, 3);
        for my $seq (1 .. 128) {
            1 while $peer->load_acquire(1) != $seq;
            die "wrong payload for sequence $seq\n" unless $peer->get(0) == -2 * $seq;
            $peer->store_release(2, $seq);
        }
        1;
    };
    warn $@ unless $ok;
    POSIX::_exit($ok ? 0 : 1);
}
my $published = eval {
    alarm 5;
    for my $seq (1 .. 128) {
        $control->set(0, -2 * $seq);
        $control->store_release(1, $seq);
        1 while $control->load_acquire(2) != $seq;
    }
    1;
};
my $error = $@;
alarm 0;
kill 'KILL', $pid unless $published;
waitpid($pid, 0);
is($?, 0, 'child acquired each publication and read its payload');
ok($published, 'parent acquired each acknowledgement') or diag $error;

open my $fh, '+<:raw', $path or die "open: $!";
defined sysseek($fh, 16, 0) or die "seek: $!";
syswrite($fh, pack('Q', 100)) == 8 or die "write: $!";
is($control->load_acquire(3), undef, 'peer header cannot grow acquire-load bounds');
ok(!$control->store_release(3, 99), 'peer header cannot grow release-store bounds');
eval { $control->incr(3) };
like($@, qr/index out of bounds/, 'peer header cannot grow counter bounds');
is($control->capacity, 3, 'reported capacity is the attached capacity');

done_testing;
