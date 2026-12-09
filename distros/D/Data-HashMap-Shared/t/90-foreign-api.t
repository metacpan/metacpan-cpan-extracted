use strict;
use warnings;
use Config;
use Cwd qw(abs_path);
use File::Copy qw(copy);
use File::Temp qw(tempdir);
use IPC::Open2 qw(open2);
use Text::ParseWords qw(shellwords);
use Test::More;
use Data::HashMap::Shared::II;
use Data::HashMap::Shared::IS;
use Data::HashMap::Shared::SI;
use Data::HashMap::Shared::SS;

# Built here, not in TMPDIR, which may be mounted noexec.
my $build = abs_path(tempdir('dhs-build-XXXXXX', DIR => '.', CLEANUP => 1));
my $tmpfs = $ENV{TMPDIR} || (-w '/dev/shm' ? '/dev/shm' : $build);
# /proc/self/maps shows resolved paths.
my $dir = abs_path(tempdir('dhs-foreign-XXXXXX', DIR => $tmpfs, CLEANUP => 1));
my @cc = shellwords($ENV{CC} || $Config{cc});
my @flags = shellwords($ENV{DHS_TEST_CFLAGS} || '-O2 -g');
my @runner = shellwords($ENV{DHS_TEST_RUNNER} || '');
my $exe = "$build/foreign-api";
my @compile = (@cc, '-std=gnu99', '-pthread', '-I.', @flags,
    'shm_api.c', 't/foreign_api.c', '-o', $exe);
is system(@compile), 0, 'built the separate C client'
    or BAIL_OUT("compiler command failed: @compile");
my $probe = "$build/foreign-api-probe";
my @probe_compile = (@cc, '-std=gnu99', '-pthread', '-I.', @flags,
    't/foreign_api_probe.c', '-o', $probe);
is system(@probe_compile), 0, 'built the C lock probe'
    or BAIL_OUT("compiler command failed: @probe_compile");

sub patch_bytes {
    my ($path, $offset, $data) = @_;
    open my $fh, '+<:raw', $path or die "$path: $!";
    seek $fh, $offset, 0 or die "$path: $!";
    print {$fh} $data or die "$path: $!";
    close $fh or die "$path: $!";
}

sub read_bytes {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "$path: $!";
    local $/;
    return <$fh>;
}

sub read_probe_line {
    my ($fh, $seconds) = @_;
    my $line = eval {
        local $SIG{ALRM} = sub { die "timed out waiting for child\n" };
        alarm $seconds;
        my $result = <$fh>;
        alarm 0;
        $result;
    };
    alarm 0;
    return $line;
}

my @types = qw(II IS SI SS);
my @sets;
for my $i (0 .. 7) {
    my $variant = $types[$i % 4];
    my $class = "Data::HashMap::Shared::$variant";
    my $prefix = "$dir/set-$i";
    my $set = $class->new_sharded($prefix, 4, 64, 48, 300);
    if ($i >= 4) {
        undef $set;
        patch_bytes("$prefix.$_", 97, "\x00\x00") for 0 .. 3;
        $set = $class->new_sharded($prefix, 4, 64, 48, 300);
    }
    $set->put($variant =~ /^S/ ? "seed\0key" : 42,
        $variant =~ /S$/ ? "seed\0value" : 17);
    push @sets, $set;
}

my $fast = Data::HashMap::Shared::II->new("$dir/fast", 16);
$fast->put(1, 0);
my $slots = Data::HashMap::Shared::II->new("$dir/slots", 16);
my $lru = Data::HashMap::Shared::SS->new("$dir/lru", 16, 2);
$lru->put(hot => 'hot_value');
$lru->put(cold => 'cold_value');
my $ttl = Data::HashMap::Shared::II->new("$dir/ttl", 16, 0, 60);
my $frozen = Data::HashMap::Shared::II->new("$dir/frozen", 16);
$frozen->put(1, 55);
$frozen->freeze;

my %before;
for my $name (qw(truncated wrong-version wrong-size)) {
    my $path = "$dir/$name";
    copy("$dir/fast", $path) or die "copy $path: $!";
    truncate($path, 8) or die "$path: $!" if $name eq 'truncated';
    patch_bytes($path, 4, pack('L<', 11)) if $name eq 'wrong-version';
    truncate($path, (-s $path) - 1) or die "$path: $!" if $name eq 'wrong-size';
    $before{$path} = read_bytes($path);
}

symlink('fast', "$dir/fast-link") or die "symlink fast-link: $!";
is system(@runner, $exe, $dir), 0,
    '32 lanes read borrowed routes and owned routes survive table free';
ok !-e "$dir/missing", 'attach never created a missing file';
for my $path (sort keys %before) {
    ok read_bytes($path) eq $before{$path}, "refused attachment left $path byte-identical";
}
for my $i (0 .. $#sets) {
    my $variant = $types[$i % 4];
    my @want = $variant =~ /S$/ ? (map "payload-$_", 0 .. 31) : (104 .. 135);
    my @got = map $sets[$i]->get($variant =~ /^S/ ? "thread-$_" : 1000 + $_), 0 .. 31;
    my $routing = $i < 4 ? 'split' : 'legacy';
    is_deeply \@got, \@want, "Perl consumes writes from all lanes for $variant with $routing routing";
}
is $fast->get(1), 100, 'Perl sees the atomic add and compare-exchange result';
is $lru->get('hot'), 'hot_value', 'clock mark kept the hot value';
ok !$lru->exists('cold') && !$lru->exists('new'), 'eviction and delete reached Perl';
ok !$ttl->exists(1), 'Perl sees the expired value as absent';
is $ttl->get(2), 22, 'Perl sees the permanent value';
is $slots->get(1), 1, 'a foreign lane reuses the slot another lane released';

for my $i (0 .. 319) {
    Data::HashMap::Shared::II->new("$dir/many-$i", 16);
}
is system(@runner, $probe, 'registry', $dir), 0,
    'writes and own-pid recovery work across more than 256 registered maps';
my $last = Data::HashMap::Shared::II->new("$dir/many-319", 16);
is $last->get(1), 700, 'Perl sees the write after same-PID recovery';
is system(@runner, $probe, 'route-detach', $dir), 0,
    'routing and releasing a shared reference bypasses the attach mutex';
is system(@runner, $probe, 'attach-race', "$dir/fast"), 0,
    'concurrent attaches share one registered mapping and release it';
is system(@runner, $probe, 'invalid-mutators', "$dir/lru"), 0,
    'invalid mutator arguments and variants do not pin a mapping';

{
    my $path = "$dir/frozen-odd-seq";
    copy("$dir/frozen", $path) or die "copy $path: $!";
    is system(@runner, $probe, 'odd-frozen', $path), 0,
        'reads report a dead frozen write as corrupt and wait out a live one';
    my %status = (ok => [0, 0], corrupt => [1, 0], again => [1, 0x80000000 | $$]);
    for my $want (sort keys %status) {
        my $copy = "$dir/frozen-$want";
        copy("$dir/frozen", $copy) or die "copy $copy: $!";
        my ($odd, $wlock) = @{$status{$want}};
        patch_bytes($copy, 64, pack('L<', $odd)) if $odd;
        patch_bytes($copy, 128, pack('L<', $wlock)) if $wlock;
        is system(@runner, $probe, 'attach-status', $copy, $want), 0,
            "readonly attach of a frozen map: $want";
    }
    my $empty = "$dir/being-created";
    open my $fh, '>', $empty or die "$empty: $!";
    close $fh;
    is system(@runner, $probe, 'attach-status', $empty, 'again'), 0,
        'an empty file is a create in progress';
    for my $case (['zeroed', "\0" x 4096, 'again', 'an all-zero header still reads as a create in progress'],
                  ['half-made', "\0" x 4 . "\x0a" . "\0" x 4091, 'corrupt',
                   'a half-written header is an interrupted create']) {
        my ($name, $bytes, $want, $what) = @$case;
        open my $out, '>', "$dir/$name" or die "$dir/$name: $!";
        print $out $bytes;
        close $out or die "$dir/$name: $!";
        is system(@runner, $probe, 'attach-status', "$dir/$name", $want), 0, $what;
    }
}

{
    my $path = "$dir/freeze-while-attached";
    my $map = Data::HashMap::Shared::II->new($path, 16);
    $map->put(1, 17);
    is system(@runner, $probe, 'attach-frozen', $path), 0,
        'a frozen map accepts readonly attaches while an older writable view is pinned';
}

{
    my $path = "$dir/live-attach";
    my $map = Data::HashMap::Shared::II->new($path, 16);
    $map->put(1, 17);
    my $holder_pid = open2(my $holder, my $hold, @runner, $probe, 'attach', $path);
    my $ready = read_probe_line($holder, 45);
    is $ready, "ready\n", 'foreign process keeps a mapping attached';
    if (defined $ready && $ready eq "ready\n") {
        my $pid = open(my $constructor, '-|', $^X, '-Mblib', '-MData::HashMap::Shared::II', '-e', '
            my $map = Data::HashMap::Shared::II->new($ARGV[0], 16);
            die "unexpected value" unless $map->get(1) == 17;
            print "reopened\n";
        ', $path);
        BAIL_OUT("cannot fork Perl constructor: $!") unless defined $pid;
        my $line = read_probe_line($constructor, 15);
        is $line, "reopened\n", 'Perl constructor completes while the foreign mapping remains attached';
        kill 'KILL', $pid unless defined $line;
        close $constructor;
    }
    close $hold;
    close $holder;
    waitpid($holder_pid, 0);
    is $?, 0, 'foreign attachment detached cleanly';
}

for my $mode (qw(writer reader)) {
    my $path = "$dir/live-$mode";
    my $map = Data::HashMap::Shared::II->new($path, 16);
    $map->put(1, 17);
    my $pid = open(my $child, '-|', @runner, $probe, $mode, $path);
    BAIL_OUT("cannot fork $mode probe: $!") unless defined $pid;
    my $ready = read_probe_line($child, 45);
    is $ready, "ready\n", "foreign process holds the $mode lock";
    if (defined $ready && $ready eq "ready\n") {
        is system(@runner, $probe, "$mode-timeout", $path), 0,
            "foreign acquisition times out behind a live $mode";
    }
    kill 'KILL', $pid;
    close $child;
    is $map->put(2, 23), 1, "Perl can write after the foreign $mode exits";
    is $map->get(1), 17, "committed value survived the $mode exit";
    is $map->stat_recoveries, 1, 'Perl recovered the dead C writer' if $mode eq 'writer';
}
{
    my $prefix = "$dir/stray-set";
    Data::HashMap::Shared::II->new_sharded($prefix, 2, 64);
    is system(@runner, $probe, 'sharded-status', $prefix, 'ok'), 0, 'a stamped set attaches';
    unlink "$prefix.1" or die "$prefix.1: $!";
    Data::HashMap::Shared::II->new("$prefix.1", 4096);
    is system(@runner, $probe, 'sharded-status', $prefix, 'incompatible'), 0,
        'an unrelated map in place of a stamped shard is incompatible, not pending';
}

done_testing;
