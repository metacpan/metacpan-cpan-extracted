use strict; use warnings; use Test::More;
use File::Temp qw(tempdir);

# A writer killed mid add or mid clear leaves total_count disagreeing with the
# buckets.  Stop it at exactly such a boundary with gdb, kill it, and check that
# the next process -- whose lock call recovers the dead writer's lock -- sees a
# sketch whose count, quantiles, min and max agree.  The last case also kills
# the recovering process mid-repair.

plan skip_all => 'author test' unless $ENV{AUTHOR_TESTING};
chomp(my $gdb = `command -v gdb 2>/dev/null`);
plan skip_all => 'gdb not found' unless $gdb && -x $gdb;
plan skip_all => 'needs the dist root' unless -f 'ddsketch.h' && -f 'Makefile.PL';

my $dir = tempdir(CLEANUP => 1);
my $probe = `ulimit -v 1500000; timeout 15 $gdb -nx -batch -iex 'set debuginfod enabled off' -ex run --args $^X -e 1 2>&1`;
plan skip_all => 'gdb cannot trace a child here (ptrace denied?)'
    unless $probe =~ /exited normally/;

# -O0 -g: breakpoints need line info, and -O0 keeps each line's stores on its side of the stop.
my $bd = "$dir/build";
mkdir $bd or die $!;
system('cp', '-r', 'Makefile.PL', 'Shared.xs', glob('*.h'), 'lib', $bd) == 0 or die 'cp failed';
my $build = `cd $bd && $^X Makefile.PL 2>&1 && make OPTIMIZE='-O0 -g' 2>&1`;
is $?, 0, 'debug build' or BAIL_OUT($build);
my @inc = ("-I$bd/blib/lib", "-I$bd/blib/arch");

sub line_in {
    my ($fn, $pat) = @_;
    open my $fh, '<', 'ddsketch.h' or die $!;
    my $in = 0;
    while (<$fh>) {
        $in = 1 if /^static\b.*\b\Q$fn\E\(/;
        return $. if $in && /\Q$pat\E/;
    }
    return;
}

my $victim = "$dir/victim.pl";
open my $v, '>', $victim or die $!;
print $v <<'VEOF';
use strict; use warnings; use Data::DDSketch::Shared;
my ($path, $op) = @ARGV;
if ($op =~ /^window_/) {
    splice @ARGV, 0, 2;
    my $d = Data::DDSketch::Shared->new($path, window => 4, buckets => 2);
    if ($op eq 'window_fill') {
        while (@ARGV) {
            my ($time, $value) = splice @ARGV, 0, 2;
            $d->add($value, $time);
        }
    } elsif ($op eq 'window_rotate') {
        print $d->add(8, 4), "\n";
    } elsif ($op eq 'window_query') {
        for my $time (@ARGV) {
            my $s = $d->stats($time);
            print join(' ', @{$s}{qw(count zero_count sum)}), "\n";
        }
    } elsif ($op eq 'window_max') {
        print $d->quantile(1, 4), "\n";
    }
    exit 0;
}
my $d = Data::DDSketch::Shared->new($path, 0.01, 2048);
if ($op eq 'recover') { $d->quantile(0.5); exit 0 }
$d->add($_) for -50 .. 50;
if    ($op eq 'add')   { $d->add(-1e6) }
elsif ($op eq 'clear') { $d->clear }
elsif ($op eq 'merge') {
    my $s = Data::DDSketch::Shared->new(undef, 0.01, 2048);
    $s->add(1e6);
    $d->merge($s);
}
VEOF
close $v;

sub run_gdb {
    my ($path, $op, $line, $ignore) = @_;
    my $cmds = "$dir/cmds";
    open my $c, '>', $cmds or die $!;
    print $c "set pagination off\nset confirm off\nset breakpoint pending on\n",
             "set debuginfod enabled off\nbreak ddsketch.h:$line\n",
             ($ignore ? "ignore 1 $ignore\n" : ''), "run\nkill\nquit\n";
    close $c;
    my $log = `ulimit -v 1500000; timeout 300 $gdb -nx -batch -x $cmds --args $^X @inc $victim $path $op 2>&1`;
    return 1 if $log =~ /Breakpoint 1[,.]/ && $log =~ /Inferior .* killed/i;
    diag $log;
    return 0;
}

sub check {
    my ($path) = @_;
    my $out = `timeout 120 $^X @inc -MData::DDSketch::Shared -e '
        my \$d = Data::DDSketch::Shared->new(q{$path}, 0.01, 2048);
        my \@q = map { \$d->quantile(\$_) } 0, 1;
        my \@v = (\$d->min, \$d->max, \$d->mean);
        print join(" ", "n=" . \$d->count, "z=" . \$d->zero_count,
                   map { defined ? sprintf("%.6g", \$_) : "undef" } \@q, \@v), "\n";
    ' 2>&1`;
    chomp $out;
    return $out;
}

sub near { my ($a, $b) = @_; abs($a - $b) <= 0.021 * abs($b) + 1e-9 }

sub consistent {
    my ($st) = @_;
    my ($n, $z, @f) = $st =~ /^n=(\d+) z=(\d+) (\S+) (\S+) (\S+) (\S+) (\S+)$/ or return 0;
    return $z == 0 && !grep { $_ ne 'undef' } @f if $n == 0;
    return 0 if $z > $n || grep { $_ eq 'undef' } @f;
    my ($q0, $q1, $mn, $mx, $mean) = @f;
    return near($q0, $mn) && near($q1, $mx) && $mn <= $mean && $mean <= $mx;
}

my @cases = (
    [ 'add: bucket counted, total not',     'add',   'dd_insert_locked', 'summary->total_count++;', 101 ],
    [ 'clear: negatives zeroed only',       'clear', 'dd_reset_slot',    'memset(dd_pos(h, slot), 0,', 0 ],
    [ 'clear: stores zeroed, summary intact', 'clear', 'dd_reset_slot',  '*dd_summary(h, slot) =', 0 ],
    [ 'merge: buckets merged, summary not',  'merge', 'dd_accumulate',  'dst->sum += src->sum;', 0 ],
);
my $k = 0;
for my $case (@cases) {
    my ($name, $op, $fn, $pat, $ignore) = @$case;
    my $line = line_in($fn, $pat);
    ok $line, "$name: anchored at ddsketch.h:" . ($line // '?') or next;
    my $path = "$dir/d" . $k++ . '.dd';
    ok run_gdb($path, $op, $line, $ignore), "$name: writer stopped there and killed";
    my $st = check($path);
    ok consistent($st), "$name: next process sees a consistent sketch" or diag $st;
}

{
    my $name = 'recovery killed mid-repair';
    my $path = "$dir/d" . $k++ . '.dd';
    my $l1 = line_in('dd_reset_slot', 'memset(dd_pos(h, slot), 0,');
    my $l2 = line_in('dd_repair_slot', 'summary->total_count = n;');
    ok $l1 && $l2, "$name: anchored" or diag 'no dd_repair_locked';
    ok run_gdb($path, 'clear', $l1, 0), "$name: writer killed mid-clear";
    ok $l2 && run_gdb($path, 'recover', $l2, 0), "$name: recovering process killed mid-repair";
    my $st = check($path);
    ok consistent($st), "$name: third process sees a consistent sketch" or diag $st;
}

sub window_run {
    my ($path, $op, @args) = @_;
    open my $out, '-|', 'timeout', 15, $^X, @inc, $victim, $path, $op, @args or die $!;
    chomp(my @rows = <$out>);
    close $out or die "$op failed with status $?";
    return \@rows;
}

sub window_oracle {
    my ($events, @times) = @_;
    my @rows;
    for my $time (@times) {
        my $epoch = int($time / 2);
        my @live = map { $_->[1] }
            grep { int($_->[0] / 2) >= $epoch - 1 && int($_->[0] / 2) <= $epoch } @$events;
        my $zeros = grep { $_ == 0 } @live;
        my $sum = 0;
        $sum += $_ for @live;
        push @rows, join(' ', scalar @live, $zeros, $sum);
    }
    return \@rows;
}

{
    my $path = "$dir/rotation.dd";
    my @events = ([0, -7], [0, 0], [0, 1], [2, -3], [2, 0], [2, 4]);
    my @times = (0, 2, 4, 6, 8);
    window_run($path, 'window_fill', map { @$_ } @events);
    is_deeply window_run($path, 'window_query', @times), window_oracle(\@events, @times),
        'rotation: intact window agrees with the oracle';

    my $line = line_in('dd_reset_slot', 'memset(dd_pos(h, slot), 0,');
    ok $line, 'rotation: breakpoint after invalidation and the negative store reset';
    ok $line && run_gdb($path, 'window_rotate', $line, 0), 'rotation: killed in the live writer reset';

    @events = grep { $_->[0] != 0 } @events;
    is_deeply window_run($path, 'window_query', @times), window_oracle(\@events, @times),
        'rotation: recovery hides the interrupted epoch and preserves the other epoch';
    is_deeply window_run($path, 'window_rotate'), [4], 'rotation: a fresh writer reuses the interrupted slot';
    push @events, [4, 8];
    is_deeply window_run($path, 'window_query', @times), window_oracle(\@events, @times),
        'rotation: reopened window agrees with the oracle after retry';
    my ($max) = @{window_run($path, 'window_max')};
    ok defined($max) && near($max, 8), 'rotation: retry clears the old positive counters';
}

done_testing;
