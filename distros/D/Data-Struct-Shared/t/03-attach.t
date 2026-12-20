use strict;
use warnings;
use Fcntl qw(SEEK_SET);
use File::Temp qw(tempdir);
use POSIX ();
use Test::More;
use Data::Struct::Shared;

local $SIG{ALRM} = sub { die "attach test timed out\n" };
alarm 10;
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/worker";
my $layout = [id => 'i64', error => 'str[24]', samples => 'u8[4,4]'];
my $s;
{
    my $mask = umask(077);
    $s = Data::Struct::Shared->new($path, $layout, mode => 0660);
    umask($mask);
}
is((stat($path))[2] & 0777, 0660, 'explicit create mode');
is $s->path, $path, 'file-backed path';
is $s->memfd, -1, 'path mapping has no owned backing descriptor';
$s->set_many(id => 75, error => 'persisted');
$s->set_at('samples', 3, 3, 41);
$s->sync;
undef $s;
my $r = Data::Struct::Shared->new($path);
is_deeply $r->layout, $layout, 'omitted layout reopens from descriptor';
is_deeply $r->snapshot, { id => 75, error => 'persisted' }, 'scalars survive reopening';
is $r->get_at('samples', 3, 3), 41, 'array survives reopening';
my $same = Data::Struct::Shared->new($path, $layout);
is $same->get('id'), 75, 'same layout attaches without zeroing';
for my $bad ([id => 'u64', @$layout[2 .. 5]],
             [@$layout[2, 3, 0, 1, 4, 5]],
             [@$layout[0 .. 4], 'u8[2,8]']) {
    eval { Data::Struct::Shared->new($path, $bad) };
    like $@, qr/layout mismatch/, 'same-size incompatible layout croaks';
}
is((stat($path))[2] & 0777, 0660, 'reopening did not change file mode');

open my $file, '+<:raw', $path or die $!;
my $from_file = Data::Struct::Shared->new_from_fd(fileno $file);
close $file or die $!;
is $from_file->get('id'), 75, 'fd attach works after original descriptor closes';
ok $from_file->memfd >= 0, 'fd attached handle owns a descriptor';
is $from_file->path, undef, 'fd attachment does not infer a path';
$r->unlink;
ok !-e $path, 'instance unlink removes path';
is $from_file->get_at('samples', 3, 3), 41, 'fd mapping survives unlink';

my $mem = Data::Struct::Shared->new_memfd('worker', $layout);
ok $mem->memfd >= 0, 'memfd exposes backing descriptor';
my $mem_attached = Data::Struct::Shared->new_from_fd($mem->memfd);
is_deeply $mem_attached->layout, $layout, 'memfd stores layout';
$mem->set(id => 99);
undef $mem;
is $mem_attached->get('id'), 99, 'attachment survives destruction of memfd creator';
$mem_attached->set_at('samples', 1, 0, 12);
my $again = Data::Struct::Shared->new_from_fd($mem_attached->memfd);
is $again->get_at('samples', 1, 0), 12, 'second memfd reopen shares arrays';

my $anon = Data::Struct::Shared->new(undef, [n => 'u16']);
is $anon->path, undef, 'anonymous path is undef';
is $anon->memfd, -1, 'anonymous mapping has no descriptor';
eval { $anon->unlink };
like $@, qr/cannot unlink/, 'cannot unlink anonymous handles';

for my $case (
    [sub { Data::Struct::Shared->new("$dir/missing") }, qr/open/],
    [sub { Data::Struct::Shared->new(undef) }, qr/layout is required/],
    [sub { Data::Struct::Shared->new_memfd('bad') }, qr/layout is required/],
    [sub { Data::Struct::Shared->new(undef, $layout, mode => 01000) }, qr/invalid mode/],
    [sub { Data::Struct::Shared->new(undef, $layout, 'mode') }, qr/option\/value pairs/],
    [sub { Data::Struct::Shared->new(undef, $layout, bogus => 1) }, qr/unknown option/],
    [sub { Data::Struct::Shared->new_from_fd(-1) }, qr/invalid file descriptor/],
    [sub { Data::Struct::Shared->new_from_fd(2147483647) }, qr/fcntl/],
) {
    eval { $case->[0]->() };
    like $@, $case->[1], 'bad attach argument croaks';
}
ok !-e "$dir/missing", 'reopen without layout does not create a path';

my $bad_path = "$dir/corrupt";
my $good = Data::Struct::Shared->new($bad_path, [arr => 'u16[2,3]', n => 'u64']);
open my $patch, '+<:raw', $bad_path or die $!;
is sysseek($patch, 36, SEEK_SET), 36, 'locate generation on disk';
is syswrite($patch, pack('L', 0xffffffff)), 4, 'set generation near wrap';
is $good->generation, 4294967295, 'generation exposes full unsigned width';
is $good->touch, 0, 'generation wraps to zero';
is $good->wait_for_change(4294967295, 0), 0, 'zero after wrapping is a change';
is sysseek($patch, 72, SEEK_SET), 72, 'locate first dimension on disk';
is syswrite($patch, pack('Q', 9223372036854775807)), 8, 'corrupt stored geometry';
is_deeply [$good->shape('arr')], [2, 3], 'attached shape uses cached dimensions';
$good->set_at('arr', 1, 2, 870);
is $good->get_at('arr', 1, 2), 870, 'array access uses cached geometry';
is length($good->get_bytes('arr')), 12, 'copy length uses cached geometry';
eval { Data::Struct::Shared->new($bad_path) };
like $@, qr/invalid struct layout/, 'path attach rejects corrupted dimension';
eval { Data::Struct::Shared->new_from_fd(fileno $patch) };
like $@, qr/invalid struct layout/, 'fd attach rejects corrupted dimension';
is sysseek($patch, 16, SEEK_SET), 16, 'locate descriptor count';
is syswrite($patch, pack('L', 0xffffffff)), 4, 'corrupt stored field count';
is_deeply [$good->fields], [qw(arr n)], 'attached enumeration uses cached field count';
$good->set(n => 19);
is $good->snapshot->{n}, 19, 'scalar lookups use cached geometry';
eval { Data::Struct::Shared->new($bad_path) };
like $@, qr/invalid struct header/, 'attach rejects excessive descriptor count';
close $patch or die $!;

symlink $bad_path, "$dir/link" or die $!;
eval { Data::Struct::Shared->new("$dir/link", $layout) };
like $@, qr/open/, 'path attach rejects symlinks';
Data::Struct::Shared->unlink($bad_path);
ok !-e $bad_path, 'class unlink removes path';
Data::Struct::Shared->unlink($bad_path);

{
    my $path = "$dir/half-created";
    Data::Struct::Shared->new($path, $layout)->set(id => 5);
    open my $fh, '+<', $path or die $!;
    binmode $fh;
    print {$fh} "\0\0\0\0" or die $!;
    close $fh or die $!;
    ok -s $path > 4, 'header written except its magic';
    eval { Data::Struct::Shared->new($path) };
    like $@, qr/invalid struct header/, 'unfinished file needs a layout';
    my $re = Data::Struct::Shared->new($path, $layout);
    is $re->get("id"), 0, 'creator with a layout reinitializes an unfinished file';
    open $fh, '>', $path or die $!;
    print {$fh} "\0" x 3 or die $!;
    close $fh or die $!;
    is(Data::Struct::Shared->new($path, $layout)->get("id"), 0, 'short unfinished file reinitialized');
}

alarm 0;
done_testing;
