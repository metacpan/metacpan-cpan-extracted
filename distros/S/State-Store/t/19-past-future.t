#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Scalar::Util qw(refaddr);
use State::Store;
use HAMT;
use HAMT::Map;

# The history as values: past and future read what undo and redo would
# reach without moving, and new builds a store with a history given to it.

my $blocks = State::Store::_live_blocks();
my $hamt   = HAMT::_live_blocks();

# A new store has nothing either way.
{
    my $s = State::Store->new('a');
    is_deeply([$s->past], [], 'a new store has no past');
    is_deeply([$s->future], [], 'and no future');
    is(scalar($s->past), 0, 'past in scalar context is how many: none');
    is(scalar($s->future), 0, 'and so is future');
}

# In the order undo and redo would reach them.
{
    my $s = State::Store->new('a');
    $s->set($_) for qw(b c d e);
    is_deeply([$s->past], [qw(a b c d)], 'the past, oldest first');
    $s->undo(2);
    is($s->current, 'c', 'two back');
    is_deeply([$s->past], [qw(a b)], 'the past is what is left to undo');
    is_deeply([$s->future], [qw(d e)], 'the future, the next to redo first');
    is(scalar($s->past), $s->undo_count, 'past in scalar context is undo_count');
    is(scalar($s->future), $s->redo_count, 'future in scalar context is redo_count');
    my ($next) = $s->future;
    $s->redo;
    is($s->current, $next, 'a redo makes the first of the future current');
    my $back = ($s->past)[-1];
    $s->undo;
    is($s->current, $back, 'and an undo the last of the past');
}

# Reading moves nothing and tells nobody.
{
    my $s = State::Store->new(1);
    $s->set(2)->set(3);
    $s->undo;
    my $told = 0;
    $s->watch(sub { $told++ });
    my @p = $s->past;
    my @f = $s->future;
    is($told, 0, 'reading the history tells no watcher');
    is($s->current, 2, 'and leaves the value');
    is($s->undo_count, 1, 'and the steps back');
    is($s->redo_count, 1, 'and forward');
}

# The stored scalars themselves, as current hands out: read-only.
{
    my $s = State::Store->new('a');
    $s->set('b')->set('c');
    $s->undo;
    ok(!eval { $_ .= '!' for $s->past; 1 }, 'a value of the past cannot be changed in place');
    like($@, qr/read-only/, 'it is read-only');
    ok(!eval { $_ .= '!' for $s->future; 1 }, 'nor one of the future');
    my @copy = $s->past;
    $copy[0] .= '!';
    is_deeply([$s->past], ['a'], 'a copy is the caller\'s own to change');
    $s->redo;
    is($s->current, 'c', 'and the history is as it was');
}

# A reference is the same reference.
{
    my $m1 = HAMT::Map->new(n => 1);
    my $m2 = $m1->set(n => 2);
    my $s = State::Store->new($m1);
    $s->set($m2);
    is(refaddr(($s->past)[0]), refaddr($m1), 'a reference in the past is the one stored');
    $s->undo;
    is(refaddr(($s->future)[0]), refaddr($m2), 'and in the future');
}

# Under a limit the past is what undo can reach, however many steps are kept
# beyond it until the next cut.
{
    my $s = State::Store->new(0, history => 3);
    $s->set($_) for 1 .. 10;
    is_deeply([$s->past], [7, 8, 9], 'only the steps the limit keeps');
    is(scalar($s->past), 3, 'and that many');
    $s->set($_) for 11 .. 60;
    is_deeply([$s->past], [57, 58, 59], 'and the same after the past has been cut');
}

# A history given to new is the history the store has.
{
    my $s = State::Store->new('c', past => [qw(a b)], future => [qw(d e)]);
    is($s->current, 'c', 'the value given');
    is($s->undo_count, 2, 'with the past to undo');
    is($s->redo_count, 2, 'and the future to redo');
    is_deeply([$s->past], [qw(a b)], 'read back the same');
    is_deeply([$s->future], [qw(d e)], 'both ways');
    $s->undo;
    is($s->current, 'b', 'undo reaches the last of the past');
    $s->undo;
    is($s->current, 'a', 'and the first');
    is($s->undo, 0, 'and no further');
    is($s->redo(9), 4, 'redo goes all the way forward');
    is($s->current, 'e', 'to the last of the future');
    $s->undo(2);
    $s->set('x');
    is($s->redo_count, 0, 'a change throws the future away, as always');
    is_deeply([$s->past], [qw(a b c)], 'and the past grows as always');
}

# Only a past, only a future, and undef for either.
{
    my $s = State::Store->new(3, past => [1, 2]);
    is_deeply([[$s->past], [$s->future]], [[1, 2], []], 'a past alone');
    $s = State::Store->new(1, future => [2, 3]);
    is_deeply([[$s->past], [$s->future]], [[], [2, 3]], 'a future alone');
    $s = State::Store->new(1, past => undef, future => undef);
    is_deeply([[$s->past], [$s->future]], [[], []], 'undef for either is none');
    $s = State::Store->new(1, past => [], future => []);
    is_deeply([[$s->past], [$s->future]], [[], []], 'and so are empty arrays');
}

# A past longer than the limit keeps its newest steps, as setting that limit
# would; the future is not limited.
{
    my $s = State::Store->new('z', past => [1 .. 10], history => 3);
    is_deeply([$s->past], [8, 9, 10], 'a past longer than the limit keeps the newest');
    $s = State::Store->new('z', history => 3, past => [1 .. 10]);
    is_deeply([$s->past], [8, 9, 10], 'whichever option comes first');
    $s = State::Store->new('z', past => [1 .. 10], future => [1 .. 10], history => 0);
    is(scalar($s->past), 0, 'a limit of 0 keeps none of it');
    is(scalar($s->future), 10, 'and the whole future');
    $s->redo(10);
    is(scalar($s->past), 0, 'and redoing it keeps no past either');
}

# The arrays are read once, when the store is made.
{
    my @past = qw(a b);
    my $s = State::Store->new('c', past => \@past);
    $past[0] = 'changed';
    push @past, 'more';
    is_deeply([$s->past], [qw(a b)], 'changing the array afterwards changes nothing');

    my @holey;
    $holey[2] = 'y';
    $s = State::Store->new('z', past => \@holey, future => [undef]);
    is_deeply([$s->past], [undef, undef, 'y'], 'an element that does not exist is undef');
    is_deeply([$s->future], [undef], 'and undef is undef');
    $s->undo(3);
    ok(!defined $s->current, 'which undo can make current');
}

{
    package Counted;
    sub TIEARRAY  { my ($c, @v) = @_; bless { v => [@v], reads => 0 }, $c }
    sub FETCHSIZE { scalar @{ $_[0]{v} } }
    sub FETCH     { $_[0]{reads}++; $_[0]{v}[$_[1]] }
    sub EXISTS    { $_[1] < @{ $_[0]{v} } }
}
{
    tie my @tied, 'Counted', qw(a b c);
    my $s = State::Store->new('d', past => \@tied);
    is_deeply([$s->past], [qw(a b c)], 'a tied array is read');
    is(tied(@tied)->{reads}, 3, 'each element once');
}

# Strings come back as they went in.
{
    my $text = "caf\x{e9} \x{263a}\nline two";
    my $bytes = "\x00\xff\x80";
    my $s = State::Store->new('now', past => [$text, $bytes]);
    my ($t, $b) = $s->past;
    is($t, $text, 'a character string');
    ok(utf8::is_utf8($t), 'still characters');
    is($b, $bytes, 'and a byte string');
}

# What a store says, given to new, is the same store.
sub same_history {
    my ($x, $y, $name) = @_;
    is_deeply([[$y->past], $y->current, [$y->future]], [[$x->past], $x->current, [$x->future]], $name);
}
sub rebuilt {
    my ($s) = @_;
    return State::Store->new($s->current, past => [$s->past], future => [$s->future],
        history => $s->history_limit);
}
{
    my $s = State::Store->new('a', history => 5);
    $s->set($_) for qw(b c d e f g);
    $s->undo(3);
    my $again = rebuilt($s);
    same_history($s, $again, 'a store built from what one says is the same');
    is($again->history_limit, 5, 'with the limit given');
    $_->undo(9) for $s, $again;
    same_history($s, $again, 'and stays the same all the way back');
    $_->redo(9) for $s, $again;
    same_history($s, $again, 'and all the way forward');
    $_->undo(2), $_->set('new') for $s, $again;
    same_history($s, $again, 'and after a change');
}

# Subclasses.
{
    package My::Store;
    our @ISA = ('State::Store');
}
{
    my $s = My::Store->new(2, past => [1], future => [3]);
    isa_ok($s, 'My::Store', 'a subclass with a history');
    is_deeply([[$s->past], [$s->future]], [[1], [3]], 'holds it');
    my $from_object = $s->new(5, past => [4]);
    isa_ok($from_object, 'My::Store', 'new called on the object');
}

# Read inside a transaction and from the validator: the history before the
# transaction, since a transaction records its step when it ends.
{
    my $s = State::Store->new(1);
    $s->set(2);
    my (@inside, @asked);
    $s->txn(sub {
        $_[0]->set(3);
        @inside = ([$_[0]->past], [$_[0]->future]);
    });
    is_deeply(\@inside, [[1], []], 'inside a transaction, the history as it was');
    is_deeply([$s->past], [1, 2], 'and the transaction one step once it ends');
    $s->validator(sub { @asked = ($_[2]->past); 1 });
    $s->set(4);
    is_deeply(\@asked, [1, 2], 'the validator can read it');
}

# The validator is asked about every value, in the order of time, each with
# the one before it, and with no store yet.
{
    my @asked;
    my $v = sub { push @asked, (defined $_[1] ? $_[1] : 'undef') . '>' . $_[0]; push @asked, 'store' if defined $_[2]; 1 };
    my $s = State::Store->new(3, past => [1, 2], future => [4, 5], validator => $v);
    is("@asked", 'undef>1 1>2 2>3 3>4 4>5', 'every value, the past, the value, then the future');
    @asked = ();
    $s->undo(2);
    $s->redo(4);
    is("@asked", '', 'and is not asked again by undo or redo');

    my $odd = sub { $_[0] % 2 };
    ok(!eval { State::Store->new(1, past => [3, 4], validator => $odd); 1 },
        'a value of the past refused');
    like($@, qr/^State::Store::new: the validator refused a value of the past/, 'says so');
    ok(!eval { State::Store->new(1, future => [3, 4], validator => $odd); 1 },
        'a value of the future refused');
    like($@, qr/^State::Store::new: the validator refused a value of the future/, 'says so');
    ok(!eval { State::Store->new(2, past => [1], future => [3], validator => $odd); 1 },
        'the value refused');
    like($@, qr/^State::Store::new: the validator refused the value/, 'says so');
    ok(!eval { State::Store->new(1, past => [1], validator => sub { die "no\n" }); 1 },
        'a validator that dies');
    is($@, "no\n", 'dies with its error');
    ok(State::Store->new(1, past => [3], future => [5], validator => $odd), 'every value odd: made');
}

# Bad options.
{
    for my $bad ('a', {}, \'x', sub { 1 }, 1) {
        ok(!eval { State::Store->new(1, past => $bad); 1 }, 'past must be an array reference: ' . (ref $bad || $bad));
        like($@, qr/^State::Store::new: past is not an array reference/, 'and says so');
    }
    ok(!eval { State::Store->new(1, future => 'x'); 1 }, 'so must future');
    like($@, qr/^State::Store::new: future is not an array reference/, 'and says so');
    ok(!eval { State::Store->new(1, past => [1], 'future'); 1 }, 'an odd number of options');
    ok(!eval { State::Store->past; 1 }, 'past on the class');
    like($@, qr/^State::Store::past: not a store/, 'is not a store');
    ok(!eval { State::Store::future(bless {}, 'State::Store'); 1 }, 'nor is something blessed into it');
    like($@, qr/^State::Store::future: not a store/, 'says future');
}

# Seeded random changes, undos, redos and rebuilds against a model in plain
# Perl, with the store read back after every one.
{
    srand(20261113);
    my $s = State::Store->new(0);
    my (@past, @future);
    my $value = 0;
    my ($bad, $next) = (0, 1);
    for my $step (1 .. 20_000) {
        my $r = rand;
        if ($r < 0.40) {
            $s->set($next);
            push @past, $value; @future = (); $value = $next++;
        }
        elsif ($r < 0.65) {
            my $n = int rand 4;
            $s->undo($n);
            for (1 .. ($n < @past ? $n : @past)) { push @future, $value; $value = pop @past }
        }
        elsif ($r < 0.90) {
            my $n = int rand 4;
            $s->redo($n);
            for (1 .. ($n < @future ? $n : @future)) { push @past, $value; $value = pop @future }
        }
        elsif ($r < 0.99) {
            $s = rebuilt($s);
        }
        else {
            $s->clear_history;
            @past = @future = ();
        }
        my $got  = join(',', $s->past) . '|' . $s->current . '|' . join(',', $s->future);
        my $want = join(',', @past) . '|' . $value . '|' . join(',', reverse @future);
        if ($got ne $want) { $bad++; diag("step $step: got $got, wanted $want") if $bad < 5 }
    }
    is($bad, 0, 'the history read back agrees with the model at every step');
}

# Nothing is left behind.
{
    for (1 .. 200) {
        my $s = State::Store->new('c', past => [1 .. 20], future => [map { "f$_" } 1 .. 20], history => 10);
        my @p = $s->past;
        my @f = $s->future;
        my $again = rebuilt($s);
        $again->undo(5);
        eval { State::Store->new(1, past => [1 .. 5], validator => sub { $_[0] < 3 }) };
        eval { State::Store->new(1, past => 'x') };
    }
}
is(State::Store::_live_blocks(), $blocks, 'no blocks of this library are left allocated');
is(HAMT::_live_blocks(), $hamt, 'nor of HAMT');

done_testing;
