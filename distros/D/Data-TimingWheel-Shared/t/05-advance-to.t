use strict;
use warnings;
use Test::More;
use File::Copy qw(copy);
use FindBin qw($Bin);
use File::Temp qw(tempdir);
use Data::TimingWheel::Shared;

my $class = 'Data::TimingWheel::Shared';
for my $geometry ([1], [3], [8], [67], [512]) {
    my $fast = $class->new(undef, @$geometry, 48);
    my $step = $class->new(undef, @$geometry, 48);
    my $range = $step->can('max_delay') ? $step->max_delay : 512;
    $range = 512 if $range > 512;
    srand(461 + join('', @$geometry));
    my (%pending, @stale);
    my ($now, $seq) = (0, 0);
    my $ok = eval {
        for my $trial (1 .. 600) {
            my $choice = rand;
            if ($choice < .69 && keys(%pending) < 48) {
                my $delay = $choice < .3 ? (32 - $now % 32) : int rand($range + 1);
                $delay = $range if $delay > $range;
                my $id = $step->add($delay, ++$seq);
                die "trial $trial: timer ids differ" unless $fast->add($delay, $seq) == $id;
                $pending{$seq} = [$id, $now + ($delay || 1)];
            } elsif ($choice < .81 && %pending) {
                my @payloads = sort { $a <=> $b } keys %pending;
                my $id = delete($pending{$payloads[int rand @payloads]})->[0];
                die "trial $trial: cancel failed" unless $step->cancel($id) && $fast->cancel($id);
                push @stale, $id;
            } elsif ($choice > .99) {
                $fast->clear;
                $step->clear;
                %pending = ();
                $now = 0;
            } else {
                my $span = int rand 110;
                my @expected;
                push @expected, $step->advance for 1 .. $span;
                my @got = $fast->advance_to($now += $span);
                die "trial $trial at tick $now: got [@got], expected [@expected]"
                    unless "@got" eq "@expected";
                push @stale, map { delete($pending{$_})->[0] } @expected;
            }
            if (@stale) {
                my $id = $stale[int rand @stale];
                die "trial $trial: stale id cancelled a timer" if $step->cancel($id) || $fast->cancel($id);
            }
            my ($next) = sort { $a <=> $b } map { $_->[1] } values %pending;
            my $due = $fast->next_due;
            die "trial $trial: next_due disagrees with schedule"
                unless defined($due) == defined($next) && (!defined($due) || $due == $next);
            die "trial $trial: clock or count differs" unless $fast->now == $step->now
                && $fast->count == $step->count && $fast->count == keys %pending;
        }
        my @expected;
        push @expected, $step->advance for 1 .. $range;
        my @got = $fast->advance_to($now + $range);
        die "final drain: got [@got], expected [@expected]" unless "@got" eq "@expected" && !$fast->count;
        1;
    };
    ok $ok, "exact firing order and state match repeated advance (@$geometry)" or diag $@;
}

{
    local $SIG{ALRM} = 'DEFAULT';
    alarm 10;
    my $w = $class->new(undef, 17, 8);
    my $far = 1 << 42;
    $w->add(2, 10);
    $w->add($far, 20);
    $w->add($far, 21);
    $w->add($far + 3, 30);
    is_deeply [$w->advance_to($far - 1)], [10], 'jump across an occupied wheel to just before a distant deadline';
    is $w->now, $far - 1, 'clock reaches the requested tick';
    is $w->next_due, $far, 'surviving timers keep their deadlines';
    is_deeply [$w->advance_to(-1)], [], 'negative target is a no-op';
    is_deeply [$w->advance_to(-123.5)], [], 'negative numeric target is a no-op';
    is_deeply [$w->advance_to(0)], [], 'past target is a no-op';
    is_deeply [$w->advance_to($far - 1)], [], 'current target is a no-op';
    is $w->now, $far - 1, 'no-op leaves the clock alone';
    is_deeply [sort { $a <=> $b } $w->advance_to($far)], [20, 21], 'fires all timers at the target';
    is_deeply [$w->advance(3)], [30], 'relative advance still fires the remaining timer';

    my $last = unpack('Q<', "\xff" x 8);
    is_deeply [$w->advance_to($last - 5)], [], 'empty wheel skips a wide span';
    is $w->now, $last - 5, 'accepts unsigned absolute ticks';
    ok !eval { $w->add(6, 99); 1 }, 'rejects a deadline beyond the tick range';
    like $@, qr/deadline exceeds the tick range/;
    $w->add(5, 40);
    is $w->next_due, $last, 'largest representable deadline is returned';
    is_deeply [$w->advance_to($last)], [40], 'fires at the largest representable tick';
    ok !eval { $w->advance; 1 }, 'relative advance cannot wrap the clock';
    like $@, qr/target exceeds the tick range/;
    is $w->now, $last, 'overflow leaves the clock alone';
    is $w->next_due, undef, 'empty after reaching the largest tick';
    alarm 0;
}

{
    package Local::Numeric;
    use overload '0+' => sub { ${$_[0]} }, fallback => 1;
}

{
    my $w = $class->new(undef, 7, 8);
    my $negative = -2.25;
    my $object = bless \$negative, 'Local::Numeric';
    $w->add(9, 9);
    is_deeply [$w->advance_to($object)], [], 'negative numeric overload is a no-op';
    is $w->now, 0, 'negative numeric overload leaves the clock alone';
    is $w->next_due, 9, 'negative numeric overload leaves the timer pending';
    $w->add($object, 1);
    is_deeply [$w->advance_to(1)], [1], 'negative overloaded delay clamps to one tick';
    for my $value ('18446744073709551616', 1e100, 0 + 'Inf', 0 + '-Inf', 0 + 'NaN') {
        eval { $w->advance_to($value) };
        like $@, qr/tick must be finite and within the tick range/, "rejects target $value";
        eval { $w->add($value, 99) };
        like $@, qr/delay must be finite and within the tick range/, "rejects delay $value";
    }
    is $w->now, 1, 'invalid targets leave the clock alone';
    is $w->count, 1, 'invalid values leave the pending timer alone';
    is_deeply [$w->advance_to(9)], [9], 'pending timer still fires after invalid values';
}

{
    my $w = $class->new(undef, 1, 2);
    my $wide = (1 << 63) + 9;
    my $object = bless \$wide, 'Local::Numeric';
    for my $delay ($wide, "$wide", $object) {
        eval { $w->add($delay, 1) };
        like $@, qr/delay exceeds the tick range/, 'unsigned delay above IV_MAX is rejected';
    }
    is $w->count, 0, 'oversized delays never schedule a one-tick timer';
    is_deeply [$w->advance_to($object)], [], 'unsigned overloaded tick is accepted';
    is $w->now, $wide, 'unsigned overloaded tick keeps its low bits';
    $w->advance_to('18446744073709551615');
    is $w->now, unpack('Q<', "\xff" x 8), 'accepts UINT64_MAX as a decimal string';
}

{
    package Local::SelfNumeric;
    our $calls = 0;
    use overload '0+' => sub { $calls++; $_[0] }, fallback => 1;
}

{
    my $w = $class->new(undef, 8, 2);
    my $object = bless {}, 'Local::SelfNumeric';
    $w->add($object, 1);
    is $Local::SelfNumeric::calls, 1, 'self-returning numeric overload runs once per delay';
    $Local::SelfNumeric::calls = 0;
    $w->advance_to($object);
    is $Local::SelfNumeric::calls, 1, 'self-returning numeric overload runs once per tick';
}

my $dir = tempdir(CLEANUP => 1);
{
    my $path = "$dir/wheel";
    copy("$Bin/data/released-0.05.tw", $path) or die "copy released fixture: $!";
    my $w = $class->new($path, 1, 1);
    is $w->now, 3, 'reopens the clock written by release 0.05';
    is $w->count, 2, 'reopens both timers written by release 0.05';
    is $w->next_due, 40, 'reads the first released deadline';
    is_deeply [$w->advance_to(100)], [20], 'fires only the first released timer';
    is $w->next_due, 133, 'reads the remaining released deadline after a jump';
    is_deeply [$w->advance_to(133)], [10], 'fires the second released timer';
}

for my $op (2, 3) {
    my $path = "$dir/interrupted-$op";
    {
        my $w = $class->new($path, 8, 2);
        $w->add(100, 100);
        $w->add(112, 112);
    }
    {
        open my $fh, '+<', $path or die $!;
        seek $fh, 48, 0 or die $!;
        read($fh, my $bytes, 8) == 8 or die 'read timer offset';
        my $timers = unpack('Q<', $bytes);
        # A dead writer left either a partial subtraction or a partial cleanup.
        write_at($fh, 72, pack('L<', 0x80000000));
        write_at($fh, 96, pack('L<', $op));
        write_at($fh, 120, pack('Q<', 64));
        write_at($fh, $timers + 8, pack('Q<', (1 << 63) | 4));
        write_at($fh, $timers + 40, pack('Q<', 5)) if $op == 3;
        close $fh or die $!;
    }
    my $w = $class->new($path, 8, 2);
    is $w->now, 64, "recovery resumes the interrupted jump (phase $op)";
    is $w->next_due, 100, "recovery preserves the earliest deadline (phase $op)";
    is_deeply [$w->advance_to(110)], [100], "recovery keeps the first timer on time (phase $op)";
    is_deeply [$w->advance_to(112)], [112], "recovery keeps the second timer on time (phase $op)";
}

sub write_at {
    my ($fh, $offset, $bytes) = @_;
    seek $fh, $offset, 0 or die $!;
    print {$fh} $bytes or die $!;
}

done_testing;
