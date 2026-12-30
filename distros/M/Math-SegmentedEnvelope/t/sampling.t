use strict;
use warnings;
use Test::More 0.96;
use Scalar::Util qw(blessed reftype);
use Math::SegmentedEnvelope qw(env perc bundle);

sub cubic { env([[0, 1], [1], [1]], is_morph => 1, morpher => sub { $_[0]**3 }) }

my $e = env([[0, 1, 0.5, -1], [0.25, 0.5, 0.25], [2, -3, 1]]);
my @times = (0.9, 0.1, 0.25, 1.3, 0, 0.6);

subtest 'at with several times' => sub {
    is_deeply([$e->at(@times)], [map { $e->at($_) } @times], 'same as one by one');
    is_deeply([$e->at()], [], 'no times, no values');
    is_deeply([cubic()->at(0.5, 1, 0)], [0.125, 1, 0], 'Perl morpher');
    my $deep = env([[0, 1], [1], [1]], is_morph => 1, morpher => sub { my @x = map { $_[0] } 1 .. 5000; $x[-1] });
    is_deeply([$deep->at(0.25, 0.5, 0.75)], [0.25, 0.5, 0.75], 'morpher growing the stack');
};

subtest 'held end value is exact whatever was evaluated before' => sub {
    my $off = 0;
    for my $n (1 .. 40) {
        my $held = env([[0, 1, 0, 1], [$n / 7, $n / 11, $n / 13], [1, 1, -0.5]], is_hold => 1);
        for my $t (0, $held->duration / 2, $held->duration * 0.99) {
            $held->at($t);
            $off++ for grep { $_ != 1 } $held->at($held->duration, 1000);
        }
    }
    is($off, 0, 'always the last level');
};

subtest 'time zero is before a jump whatever was evaluated before' => sub {
    my $off = 0;
    for my $n (1 .. 100) {
        my $jump = env([[0, 1, 0.5, 0.8, 0.6, 1], [0, map { $n / $_ } 7, 11, 13, 17], [1, 1, 1, 1, 1]]);
        for my $part (0.2, 0.5, 0.7, 0.99) {
            $jump->at($jump->duration * $part);
            $off++ if $jump->at(0) != 0;
        }
    }
    is($off, 0, 'always the first level');
};

subtest 'static is a plain code reference' => sub {
    my $s = $e->static;
    is(blessed($s), 'Math::SegmentedEnvelope::Static', 'class');
    is(reftype($s), 'CODE', 'no overloading in between');
    is($s->(0.6), $e->at(0.6), 'one time');
    is($s->call(0.6), $e->at(0.6), 'call method');
    is_deeply([$s->(@times)], [$e->at(@times)], 'several times');
    is_deeply([$s->call(@times)], [$e->at(@times)], 'call with several times');
    my $before = $s->(0.6);
    $e->clone->static;
    my $copy = $e->clone;
    my $cs = $copy->static;
    $copy->level(1, 100);
    undef $copy;
    is($cs->(0.25), $e->at(0.25), 'independent of the envelope');
    is(join(',', map { $s->($_) } 0.1, 0.2), join(',', $e->at(0.1, 0.2)), 'inside map');
    is(cubic()->static->(0.5), 0.125, 'Perl morpher, temporary object');
};

subtest 'packed_table' => sub {
    is_deeply([unpack 'd*', $e->packed_table('f64', 16)], [$e->table(16)], 'f64');
    is($e->packed_table('f32', 16), pack('f*', $e->table(16)), 'f32');
    is(length $e->packed_table('f32'), 4 * 1024, 'default size');
    is($e->packed_table('f32', 16, 2, 0.1, 0.7), pack('f*', $e->table(16, 2, 0.1, 0.7)), 'cycles and range');
    my $loud = env([[-2, 2], [1], [1]]);
    is_deeply([unpack 's*', $loud->packed_table('s16', 8)], [-32767, -32767, -32767, -16384, 0, 16384, 32767, 32767], 's16 scales and clips');
    is_deeply([unpack 'd*', cubic()->packed_table('f64', 2)], [0, 0.125], 'Perl morpher');
    ok(!eval { $e->packed_table('u8', 4); 1 }, 'unknown format');
    like($@, qr/u8/, 'names the format');
    ok(!eval { $e->packed_table('f32', 0); 1 }, 'size must be positive');
};

subtest 'bundle' => sub {
    my $x = env([[0, 1], [1], [1]]);
    my $y = env([[5, 3], [2], [1]], is_hold => 1);
    my $b = bundle(x => $x, y => $y, c => cubic());
    is_deeply([$b->names], [qw(x y c)], 'names keep their order');
    is($b->duration, 2, 'duration is the longest');
    is($b->envelope('y'), $y, 'envelope');
    is_deeply([$b->at(0.5)], [$x->at(0.5), $y->at(0.5), 0.125], 'at');
    is_deeply([$b->at(0.5, 0.25)], [map { $b->at($_) } 0.5, 0.25], 'several times, one row after another');
    is_deeply($b->at_hash(0.5), {x => 0.5, y => 4.5, c => 0.125}, 'at_hash');
    is_deeply([$b->table(4)], [map { $b->at($_ * 0.5) } 0 .. 3], 'table is interleaved over the full duration');
    is($b->packed_table('f32', 4, 1, 0, 1), pack('f*', $b->table(4, 1, 0, 1)), 'packed_table');
    $x->level(1, 10);
    is(($b->at(0.5))[0], 5, 'follows changes to its envelopes');

    my @many = map { ("e$_" => env([[$_, $_], [1], [1]])) } 1 .. 40;
    is_deeply([bundle(@many)->at(0, 1)], [1 .. 40, 1 .. 40], 'many envelopes');

    for my $bad (['no envelopes'], ['odd list', 'x'], ['not an envelope', x => 1], ['duplicate', x => $x, x => $y]) {
        my ($name, @args) = @$bad;
        ok(!eval { bundle(@args); 1 }, $name);
    }
};

subtest 'at_hash and at leave no trace of a dying morpher' => sub {
    my $bad = env([[0, 1], [1], [1]], is_morph => 1, morpher => sub { die "boom\n" });
    for my $call ([at => 0.5], [at => 0.1, 0.2], [table => 4], [packed_table => 'f32', 4]) {
        my ($method, @args) = @$call;
        ok(!eval { bundle(a => $bad)->$method(@args); 1 }, "bundle $method");
        is($@, "boom\n", 'error text');
        ok(!eval { $bad->$method(@args); 1 }, $method);
    }
};

done_testing;
