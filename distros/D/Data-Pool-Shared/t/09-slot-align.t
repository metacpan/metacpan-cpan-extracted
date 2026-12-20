use strict;
use warnings;
use Test::More;
use Config;
use File::Temp qw(tempdir);
use POSIX qw(_SC_PAGESIZE sysconf);
use Data::Pool::Shared;

my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/aligned";
my $page = sysconf(_SC_PAGESIZE);
my $p = Data::Pool::Shared->new($path, 3, 65, 0640, align => $page);
is((stat $path)[2] & 0777, 0640, 'positional mode works with options');
{
    my $saved = umask 0277;
    Data::Pool::Shared->new("$dir/umask", 1, 1, 0660);
    umask $saved;
    is((stat "$dir/umask")[2] & 0777, 0660, 'requested mode survives a narrowing umask');
}
is $p->align, $page, 'page alignment accessor';
is $p->stats->{align}, $page, 'page alignment statistic';
my $slots = $p->alloc_n(3, 0);
is_deeply $slots, [0, 1, 2], 'all slots allocated';
is $p->data_ptr % $page, 0, 'data region starts on a page boundary';
for my $i (@$slots) {
    is $p->ptr($i), $p->data_ptr + $i * $page, "page-aligned pointer for slot $i";
    $p->set($i, chr(65 + $i) x 65);
}
undef $p;

$p = Data::Pool::Shared->new($path, 3, 65);
is $p->align, $page, 'file reopen uses recorded alignment';
is $p->ptr(2) % $page, 0, 'reopened mapping is page aligned';
is $p->get(2), 'C' x 65, 'reopened mapping finds payload at its aligned offset';
my $live = \$p->slot_sv(1);
is $$live, 'B' x 65, 'slot_sv uses the aligned stride';
eval { Data::Pool::Shared->new($path, 3, 65, align => 64) };
like $@, qr/geometry mismatch/, 'explicit alignment must match on reopen';

for my $case (
    ['Data::Pool::Shared',        [3], 'abc'],
    ['Data::Pool::Shared::I32',   [],  -7],
    ['Data::Pool::Shared::I64',   [],  5_000_000_000],
    ['Data::Pool::Shared::F64',   [],  1.25],
    ['Data::Pool::Shared::Str',   [3], 'abc'],
) {
    my ($class, $width, $value) = @$case;
    my $anon = $class->new(undef, 2, @$width, align => 64);
    my $memfd = $class->new_memfd('aligned', 2, @$width, align => 64);
    my $attached = $class->new_from_fd($memfd->memfd);
    for my $pool ($anon, $attached) {
        $pool->alloc_n(2, 0);
        is $pool->ptr(0) % 64, 0, "$class first payload is aligned";
        is $pool->ptr(1) - $pool->ptr(0), 64, "$class stride is aligned";
        $pool->set(1, $value);
        is $pool->get(1), $value, "$class access uses the padded stride";
    }
    is $memfd->get(1), $value, "$class memfd and attached handles agree";
}

for my $align (undef, 0, -64, 3, 2, 64.5, 'abc', 2 * $page, 2**32 + 64) {
    eval { Data::Pool::Shared::I32->new_memfd('invalid', 2, align => $align) };
    like $@, qr/align must be/, 'invalid alignment rejected';
}

my $oversized = "$dir/oversized";
for my $case ([new => undef], [new => $oversized], [new_memfd => 'oversized']) {
    my ($method, $label) = @$case;
    eval { Data::Pool::Shared->$method($label, 2**32, 7, meta_size => 2**32 - 1) };
    like $@, qr/capacity exceeds UINT32_MAX/, "$method rejects capacity above the 32-bit counter";
}
ok !-e $oversized, 'oversized request leaves no backing file';

{
    my $legacy = "$dir/legacy";
    open my $fh, '>:raw', $legacy or die "open: $!";
    print {$fh} pack('L4Q5x8L2x8Q5x8', 0x504F4C31, 2, 7, 0,
                     3, 173, 152, 128, 136, 1, 0, 1, 0, 0, 0, 0),
                pack('QL4', 2, 0, $$, 0, 0), "\0" x 7, 'release', "\0" x 7;
    close $fh or die "close: $!";
    my $old = Data::Pool::Shared->new($legacy, 3, 7);
    is $old->align, 0, 'released format has default alignment';
    is $old->meta_size, 0, 'released format has no metadata';
    is $old->get(1), 'release', 'reads payload from the released layout';
    is $old->ptr(1) - $old->data_ptr, 7, 'released layout keeps its packed stride';
    my $idx = $old->try_alloc;
    is $idx, 0, 'allocation works on a released-format pool';
    $old->set($idx, 'updated');
    is $old->get($idx), 'updated', 'new writes work on the released layout';
    is $old->get(1), 'release', 'legacy neighboring payload stays intact';
}

SKIP: {
    skip 'oversized legacy fixture requires 64-bit addresses', 3 if $Config{ptrsize} < 8;
    my $legacy = "$dir/large-legacy";
    my $capacity = 2**32;
    my $owners_off = 128 + $capacity / 8;
    my $data_off = $owners_off + $capacity * 4;
    my $total = $data_off + $capacity;

    open my $fh, '+>:raw', $legacy or die "open: $!";
    truncate($fh, $total) or skip "cannot size sparse legacy file: $!", 3;
    print {$fh} pack('L4Q5x8L2x8Q5x8', 0x504F4C31, 2, 1, 0,
                     $capacity, $total, $data_off, 128, $owners_off, 1, (0) x 6),
                pack('Q', 2);
    seek($fh, $owners_off + 4, 0) or die "seek: $!";
    print {$fh} pack('L', $$);
    seek($fh, $data_off + 1, 0) or die "seek: $!";
    print {$fh} 'Z';
    close $fh or die "close: $!";

    my $old = eval { Data::Pool::Shared->new($legacy, $capacity, 1) };
    my $error = $@;
    skip 'cannot map sparse legacy fixture in this address space', 3
        if $error =~ /mmap.*Cannot allocate memory/;
    die $error if $error;
    is $old->capacity, $capacity, 'large released-format pool still opens';
    $old->scan_from(0);
    is $old->try_alloc, 0, 'large legacy mapping still allocates';
    is $old->get(1), 'Z', 'large legacy mapping uses the recorded payload offset';
}

done_testing;
