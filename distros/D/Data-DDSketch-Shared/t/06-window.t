use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Data::DDSketch::Shared;

my $class = 'Data::DDSketch::Shared';
my $dir = tempdir(CLEANUP => 1);

sub near {
    my ($got, $want, $name) = @_;
    ok defined($got) && abs($got - $want) <= 0.010001 * abs($want), $name
        or diag "got " . ($got // 'undef') . ", expected about $want";
}

sub exception {
    my ($code) = @_;
    local $@;
    eval { $code->(); 1 } ? '' : $@;
}

my $width = 2.5;
my $buckets = 4;
my $dd = $class->new(undef, window => $width * $buckets, buckets => $buckets);
my @events;
my $check = sub {
    my ($now) = @_;
    my $start = (int($now / $width) - $buckets + 1) * $width;
    my $end = (int($now / $width) + 1) * $width;
    my @live = sort { $a <=> $b } map { $_->[1] }
        grep { $_->[0] >= $start && $_->[0] < $end } @events;
    my $sum = 0;
    $sum += $_ for @live;
    my $zeros = grep { $_ == 0 } @live;
    my $expected = {
        count => scalar(@live), zero_count => $zeros, sum => $sum,
        min => $live[0], max => $live[-1],
        mean => @live ? unpack('d', pack('d', $sum / @live)) : undef,
    };
    for my $key (sort keys %$expected) {
        is $dd->$key($now), $expected->{$key}, "$key at $now";
    }
    my $stats = $dd->stats($now);
    is_deeply { map { $_ => $stats->{$_} } keys %$expected }, $expected, "stats at $now";
    for my $q (0, 0.1, 0.5, 0.9, 0.99, 1) {
        my $got = $dd->quantile($q, $now);
        if (@live) {
            near $got, $live[int($q * $#live)], "q=$q at $now";
        } else {
            is $got, undef, "empty q=$q at $now";
        }
    }
    is $dd->median($now), $dd->quantile(0.5, $now), "median forwards time $now";
    return scalar @live;
};

for my $event ([0, -9, 0], [2.49, 5], [2.5, -2, 0, 4], [5, -8],
               [7.5, 2], [9.99, 10], [10, 3, 4], [17.5, -6], [36, -1, 0, 7]) {
    my ($t, @values) = @$event;
    push @events, map { [$t, $_] } @values;
    if (@values > 1) {
        is $dd->add_many(\@values, $t), scalar @values, "batch size at $t";
        $check->($t);
    } else {
        my $n = $dd->add($values[0], $t);
        is $n, $check->($t), "add returns live count at $t";
    }
    $check->((int($t / $width) + 1) * $width);
}
$check->(46);
$check->(36);  # An expiration-only read leaves the ring untouched.
is $dd->insert(3, 34), 1, 'late insert inside the retained window';
push @events, [34, 3];
like exception(sub { $dd->add(99, 24) }), qr/retained window/, 'stale insert cannot overwrite a newer slot';
like exception(sub { $dd->add_many([99, 'Inf'], 45) }), qr/not finite/, 'invalid batch cannot rotate a slot';
$check->(36);
$dd->clear;
@events = ();
$check->(36);
is $dd->add(8, 0), 1, 'clear permits a new explicit timeline';
near $dd->quantile(1, 0), 8, 'reusing a cleared slot does not bring back old values';

my $one = $class->new(undef, 0.01, 512, window => 2, buckets => 1);
is $one->add(3, 1.99), 1, 'one time bucket accepts data';
is $one->count(2), 0, 'one time bucket expires at the boundary';
is $one->add(4, 2), 1, 'one time bucket rotates';
near $one->quantile(0, 2), 4, 'rotation cleared the old positive counter';

{
    my $boundary = $class->new(undef, 0.01, 512, window => 1, buckets => 93);
    $boundary->add(2, 0);
    is $boundary->count(1 - 2**-53), 1, 'first epoch is live just before a full window';
    is $boundary->count(1), 0, 'first epoch expires exactly one second later with 93 buckets';
    is $boundary->add(3, 1), 1, 'insert at the full-window boundary reuses the first slot';
    near $boundary->quantile(0, 1), 3, 'boundary rotation clears the first store';

    my $thirds = $class->new(undef, 0.01, 512, window => 1, buckets => 3);
    my $below = 0x1.5555555555555p-2;
    my $above = $below + 2**-54;
    $thirds->add(2, $below);
    $thirds->add(3, $above);
    is $thirds->count($below), 1, 'largest double below one third stays in the first epoch';
    is $thirds->count($above), 2, 'next double enters the second epoch';

    my $wide = $class->new(undef, 0.01, 512, window => 1e308, buckets => 93);
    $wide->add(2, 0);
    is $wide->count(1e308), 0, 'epoch calculation handles a product larger than a double';
}

for my $args ([window => 1], [buckets => 2], [window => 0, buckets => 2],
              [window => 'Inf', buckets => 2], [window => 1, buckets => 0],
              [window => 1, buckets => 2.5], [window => 1, buckets => 2**32],
              [window => 1, buckets => 2, buckets => 3]) {
    like exception(sub { $class->new(undef, @$args) }), qr/window|buckets/,
        'invalid options: ' . join(' ', @$args);
}
for my $time (-1, 'NaN', 'Inf', 'bad') {
    like exception(sub { $dd->count($time) }), qr/time must be/, "rejects invalid time $time";
}
{
    package WindowTestNumber;
    use overload '0+' => sub { $_[0][0] }, fallback => 1;
}
for my $case (
    [ {}, 'hash reference' ], [ [], 'array reference' ], [ bless({}, 'WindowTestPlain'), 'plain object' ],
    [ bless(['bad'], 'WindowTestNumber'), 'nonnumeric overload' ],
    [ bless([{}], 'WindowTestNumber'), 'reference from overload' ],
) {
    my ($time, $name) = @$case;
    like exception(sub { $dd->add(99, $time) }), qr/time must be/, "rejects $name as insertion time";
}
is $dd->add(9, bless(['1.25'], 'WindowTestNumber')), 2, 'numeric overload supplies a valid time';
like exception(sub { $dd->add(1, 1e100) }), qr/window epoch/, 'unrepresentable time rejected';
is $dd->count(0), 2, 'sketch usable after timestamp errors';

my $path = "$dir/window.dd";
my $src = $class->new($path, 0.01, 512, 0640, buckets => 3, window => 6);
is((stat $path)[2] & 0777, 0640, 'window options follow the positional mode');
$src->add(-11, 0);
$src->add(0, 2);
$src->add(-2, 4);
$src->add(8, 6);
my $peer = $class->new($path, 0.02, 32, window => 1, buckets => 1);
is_deeply [@{$peer->stats(6)}{qw(window buckets num_buckets count)}], [6, 3, 512, 3],
    'reopen uses stored geometry and live counts';
$src->freeze;
my $ro = $class->new_readonly($path);
is $ro->stats(8)->{count}, 2, 'read-only stats filter epochs';
is $ro->min(8), -2, 'read-only min drops expired extrema';
near $ro->quantile(1, 8), 8, 'read-only quantile walks live stores';
is $ro->count(12), 0, 'frozen window expires without a writer';
is $ro->count(6), 3, 'read-only expiration leaves stores intact';
for my $write (sub { $ro->add(2, 8) }, sub { $ro->add_many([2], 8) },
               sub { $ro->clear }, sub { $ro->merge($peer, 8) }) {
    like exception($write), qr/frozen \(read-only\)/, 'window mutator rejects PROT_READ handle';
}

my $dst = $class->new(undef, 0.01, 512, window => 6, buckets => 3);
$dst->add(4, 4);
$dst->merge($ro, 6);
is_deeply [@{$dst->stats(6)}{qw(count zero_count sum min max)}], [4, 1, 10, -2, 8],
    'merge combines live counts and summaries';
near $dst->quantile(0, 6), -2, 'merge combines live logarithmic counters';
is $dst->count(8), 3, 'merged zero expires in its original epoch';
is $dst->count(10), 1, 'merged cohort expires separately';
$dst->merge($ro, 10);
is $dst->count(10), 2, 'merge excludes already expired source epochs';
like exception(sub { $dst->merge($class->new(undef, 0.01, 512), 6) }), qr/geometry mismatch/,
    'cannot merge a cumulative sketch into a window';

{
    my $legacy = "$dir/legacy.dd";
    my ($n, $bias, $alpha) = (512, 256, 0.01);
    my $gamma = (1 + $alpha) / (1 - $alpha);
    my $neg = 256 + 1024 * 16 + 128;
    my $pos = $neg + $n * 8;
    my $header = pack 'L<4 d<3 Q<2 d<3 Q<4', 0x4B534444, 2, $n, $bias,
        $gamma, 1 / log($gamma), $alpha, 3, 1, 0, -1, 1, $neg, $pos, $pos + $n * 8, 256;
    my $store = pack 'Q<*', (0) x $bias, 1, (0) x ($n - $bias - 1);
    open my $fh, '>:raw', $legacy or die $!;
    print {$fh} $header, "\0" x ($neg - length $header), $store, $store or die $!;
    close $fh or die $!;
    my $old = $class->new($legacy, window => 6, buckets => 3);
    is $old->count(1000), 3, 'released v2 layout opens as cumulative';
    near $old->quantile(0), -1, 'legacy negative store offset';
    near $old->quantile(1), 1, 'legacy positive store offset';
    is $old->add(2), 4, 'legacy file remains writable';
    $old->freeze;
    is $class->new_readonly($legacy)->sum(1000), 2, 'legacy file reopens frozen';
}

done_testing;
