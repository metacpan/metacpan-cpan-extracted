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

# A probe run that prints one line of measurements: (line, exit status).
sub probe_line {
    open my $out, '-|', @runner, $probe, @_ or die "$_[0]: $!";
    my $line = <$out>;
    close $out;
    chomp $line if defined $line;
    return ($line, $?);
}

sub within {
    my ($ns, $limit, $what) = @_;
    SKIP: {
        skip 'timing under DHS_TEST_RUNNER', 1 if @runner;
        ok defined $ns && $ns =~ /^\d+$/ && $ns < $limit, $what
            or diag "$what: " . ($ns // 'no measurement') . ' ns';
    }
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
    # TTL makes incr and CAS take the write lock behind the reader. The plain
    # map exercises their read-lock fast path behind the writer.
    my $map = Data::HashMap::Shared::II->new($path, 16, 0, $mode eq 'reader' ? 300 : 0);
    $map->put(1, 17);
    my $pid = open(my $child, '-|', @runner, $probe, $mode, $path);
    BAIL_OUT("cannot fork $mode probe: $!") unless defined $pid;
    my $ready = read_probe_line($child, 45);
    is $ready, "ready\n", "foreign process holds the $mode lock";
    if (defined $ready && $ready eq "ready\n") {
        my ($timings, $status) = probe_line("$mode-timeout", $path);
        is $status, 0,
            "foreign acquisition times out behind a live $mode";
        my @overshoot = split ' ', $timings // '';
        my @ops = ($mode eq 'writer' ? qw(get exists) : (), qw(put add delete incr cas));
        for my $us (500, 2000, $mode eq 'writer' ? 1000 : ()) {
            for my $op ($us == 1000 ? 'get after invalid setter' : @ops) {
                my $what = "$op with a ${us} us budget behind a $mode";
                within(shift @overshoot, 1_500_000, "$what has median overshoot below 1.5 ms");
                within(shift @overshoot, 5_000_000, "$what has worst overshoot below 5 ms");
            }
        }
        if ($mode eq 'writer') {
            my ($line, $rc) = probe_line('observe-timeout', $path);
            is $rc, 0, 'an observer times out behind a live writer and leaves its lock alone';
            my ($sub_ms, $spinning, $sleeping) = split ' ', $line // '';
            within($sub_ms, 300_000, 'a 500 us observer ends within 0.3 ms of its deadline');
            within($spinning, 300_000, 'a 1 ms observer ends within 0.3 ms of its deadline');
            within($sleeping, 300_000, 'a 20 ms observer ends within 0.3 ms of its deadline');
        }
    }
    kill 'KILL', $pid;
    close $child;
    if ($mode eq 'writer') {
        my ($spent, $rc) = probe_line('observe-stale', $path);
        is $rc, 0, 'an observer reports a dead writer as stale and recovers nothing';
        within($spent, 2_000_000, 'it reports stale within 2 ms');
    }
    is $map->put(2, 23), 1, "Perl can write after the foreign $mode exits";
    is $map->get(1), 17, "committed value survived the $mode exit";
    is $map->stat_recoveries, 1, 'Perl recovered the dead C writer' if $mode eq 'writer';
}
{
    my $lru = Data::HashMap::Shared::SS->new("$dir/obs-lru", 64, 32, 300);
    $lru->put(a => 'alpha');
    $lru->put(b => 'beta');
    $lru->put_ttl(gone => 'old', 1);
    Data::HashMap::Shared::II->new("$dir/obs-grow", 100_000);
    my $set = Data::HashMap::Shared::SS->new_sharded("$dir/obs-set", 4, 64);
    $set->put("k$_", "v$_") for 0 .. 15;
    undef $set;
    sleep 2;
    my $before = read_bytes("$dir/obs-lru");
    is system(@runner, $probe, 'observe', $dir), 0,
        'an observer reads live, growing, sharded and frozen maps and refuses writes';
    ok read_bytes("$dir/obs-lru") eq $before, 'observing left the LRU and TTL map byte-identical';
    is $lru->get('a'), 'alpha', 'Perl still reads the observed map';

    my $odd = "$dir/obs-odd";
    Data::HashMap::Shared::II->new($odd, 16)->put(1, 17);
    patch_bytes($odd, 64, pack('L<', 7));
    my ($spent, $rc) = probe_line('observe-stale', $odd);
    is $rc, 0, 'an odd sequence with no lock holder is stale to an observer';
    within($spent, 2_000_000, 'it reports stale within 2 ms');

    my $torn = "$dir/obs-torn";
    Data::HashMap::Shared::SS->new($torn, 16, 0, 0, 0, 4 << 20);
    my ($line, $torn_rc) = probe_line('observe-torn', $torn);
    is $torn_rc, 0, 'reads under a nonstop large-value writer return whole versions';
    my (undef, $torn_over, $odd_over) = split ' ', $line // '';
    within($torn_over, 1_000_000, 'a read torn on every pass still ends within 1 ms of its deadline');
    within($odd_over, 1_000_000, 'so does one that keeps seeing an odd seq move with no holder');
}

{
    Data::HashMap::Shared::II->new("$dir/add-II", 16);
    Data::HashMap::Shared::IS->new("$dir/add-IS", 16);
    Data::HashMap::Shared::SI->new("$dir/add-SI", 16);
    Data::HashMap::Shared::SS->new("$dir/add-SS", 16);
    Data::HashMap::Shared::II->new("$dir/add-full", 1);
    Data::HashMap::Shared::SS->new("$dir/add-arena", 16, 0, 0, 0, 4096);
    my $ttl_map = Data::HashMap::Shared::SS->new("$dir/add-ttl", 64, 0, 300);
    $ttl_map->put_ttl(stale => 'old', 1);
    $ttl_map->put(live => 'held');
    sleep 2;
    is system(@runner, $probe, 'add', $dir), 0,
        'add inserts once, reports a live key as existing and a full map as too large';
    is $ttl_map->get('stale'), 'fresh', 'an expired key counts as absent';
    my (undef, $left) = $ttl_map->get_with_ttl('stale');
    ok $left > 250 && $left <= 300, 'the default TTL applies to a replaced expired key';
    is $ttl_map->get('live'), 'held', 'a live key keeps its value';
    is +($ttl_map->get_with_ttl('perm'))[1], 0, 'ttl 0 adds a permanent key';
    my (undef, $short) = $ttl_map->get_with_ttl('short');
    ok $short >= 1 && $short <= 7, 'an explicit ttl applies';
}

{
    my $split = Data::HashMap::Shared::SS->new_sharded("$dir/tools-split", 4, 1024);
    $split->put("r$_", "v$_") for 0 .. 199;
    Data::HashMap::Shared::II->new_sharded("$dir/tools-legacy", 4, 1024);
    patch_bytes("$dir/tools-legacy.$_", 97, "\x00\x00") for 0 .. 3;
    my $legacy = Data::HashMap::Shared::II->new_sharded("$dir/tools-legacy", 4, 1024);
    $legacy->put($_, $_) for 0 .. 199;
    my $tools = Data::HashMap::Shared::II->new("$dir/tools", 64);
    is system(@runner, $probe, 'lock-tools', $dir), 0,
        'shard index, file identity, writer state and repair match the lock paths';
    is $tools->get(1), 91, 'Perl sees a write after the lanes repaired the lock';
}

{
    my $late = Data::HashMap::Shared::II->new("$dir/late", 64);
    is system(@runner, $probe, 'late-lock', "$dir/late"), 0,
        'a lane already past its deadline takes a free lock and times out on a held one';
    is $late->get(1), 5, 'Perl sees the late lane\'s increment';
}

{
    Data::HashMap::Shared::II->new("$dir/reaped", 64);
    is system(@runner, $probe, 'reaped-holder', "$dir/reaped"), 0,
        'a holder reaped while its liveness is checked is judged dead';
}

{
    Data::HashMap::Shared::II->new("$dir/pending", 64);
    is system(@runner, $probe, 'pending-signal', "$dir/pending"), 0,
        'a write holds signals for one already pending when it took the lock';
}

{
    my $prefix = "$dir/race";
    my $set = Data::HashMap::Shared::SS->new_sharded($prefix, 4, 8192, 8000, 300);
    pipe my $gate_r, my $gate_w or die "pipe: $!";
    my $racer = '
        my $s = Data::HashMap::Shared::SS->new_sharded($ARGV[0], 4, 8192, 8000, 300);
        $| = 1;
        print "ready\n";
        1 while <STDIN>;
        for my $i (reverse 0 .. 19999) { print "$i $ARGV[1]\n" if $s->add("race-$i", $ARGV[1]) }
    ';
    my @racers = ((map [$_, @runner, $probe, 'add-race', $prefix, $_], qw(c0 c1)),
                  (map [$_, $^X, '-Mblib', '-MData::HashMap::Shared::SS', '-e', $racer, $prefix, $_], qw(p0 p1 p2)));
    my %pid;
    for my $r (@racers) {
        my ($tag, @cmd) = @$r;
        my $pid = fork;
        BAIL_OUT("fork: $!") unless defined $pid;
        if (!$pid) {
            close $gate_w;
            open STDIN, '<&', $gate_r or die "stdin: $!";
            open STDOUT, '>', "$dir/race-$tag" or die "stdout: $!";
            exec @cmd or die "exec: $!";
        }
        $pid{$tag} = $pid;
    }
    close $gate_r;
    my $deadline = time + 60;
    my $ready = sub {
        my $tag = shift;
        open my $fh, '<', "$dir/race-$tag" or return 0;
        my $line = <$fh>;
        return defined $line && $line eq "ready\n";
    };
    select undef, undef, undef, 0.05 until time > $deadline || !grep !$ready->($_), keys %pid;
    ok !grep(!$ready->($_), keys %pid), 'all racers attached before the start';
    close $gate_w;
    my %fail;
    for my $tag (sort keys %pid) {
        my $done = eval {
            local $SIG{ALRM} = sub { die "timeout\n" };
            alarm 120;
            waitpid $pid{$tag}, 0;
            alarm 0;
            1;
        };
        alarm 0;
        if (!$done) { kill 'KILL', $pid{$tag}; waitpid $pid{$tag}, 0; }
        $fail{$tag} = $? unless $done && $? == 0;
    }
    is_deeply \%fail, {}, 'every racer finished';
    my (%winners, %by);
    for my $tag (sort keys %pid) {
        open my $fh, '<', "$dir/race-$tag" or die "$dir/race-$tag: $!";
        <$fh>;
        while (my $line = <$fh>) {
            my ($i, $value) = split ' ', $line;
            push @{$winners{$i}}, $value;
            $by{substr $value, 0, 1}++;
        }
    }
    my @wrong = grep { @{$winners{$_} || []} != 1 } 0 .. 19999;
    is scalar(@wrong), 0, 'C lanes and Perl processes: exactly one winner per key'
        or diag "first bad round $wrong[0]: @{$winners{$wrong[0]} || ['none']}";
    my @mismatch = grep { $winners{$_} && @{$winners{$_}} == 1 &&
        ($set->get("race-$_") // '') ne $winners{$_}[0] } 0 .. 19999;
    is scalar(@mismatch), 0, 'each key holds its winner\'s value';
    ok $by{c} && $by{p}, sprintf "both C and Perl won rounds (C %d, Perl %d)", $by{c} // 0, $by{p} // 0;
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
