use v5.36;
use Test::More;
use Scalar::Util qw(weaken isweak);
use Digest::SHA qw(sha256_hex);
use Steriol::Encoder;
use Steriol::Encoder::PP;
use Steriol::Decoder;

# Robustness: FREEZE methods that change the data being written, cyclic
# weak references, deep nesting, magic read once, and the bytes of one
# large structure pinned.

my @enc = (Steriol::Encoder->new({ freeze_callbacks => 1 }), Steriol::Encoder::PP->new({ freeze_callbacks => 1 }));
my $dec = Steriol::Decoder->new;
our (@data, %h);

package Grow   { sub FREEZE ($s, $f) { push @main::data, 1 .. 1000; 'g' }  sub THAW ($c, $f, @a) { bless {}, $c } }
package Swap   { sub FREEZE ($s, $f) { $main::data[2] = 'new'; 'w' }      sub THAW ($c, $f, @a) { bless {}, $c } }
package Clear  { sub FREEZE ($s, $f) { @main::data = (); 'c' }            sub THAW ($c, $f, @a) { bless {}, $c } }
package Undef  { sub FREEZE ($s, $f) { undef @main::data; 'u' }           sub THAW ($c, $f, @a) { bless {}, $c } }
package Rekey  { sub FREEZE ($s, $f) { delete $main::h{a}; $main::h{"k$_"} = $_ for 1 .. 100; 'r' }
                 sub THAW ($c, $f, @a) { bless {}, $c } }
package Same   { sub FREEZE ($s, $f) { delete $main::h{a}; $main::h{zz} = 1; 's' } sub THAW ($c, $f, @a) { bless {}, $c } }
package Wipe   { sub FREEZE ($s, $f) { %main::h = (); 'x' }               sub THAW ($c, $f, @a) { bless {}, $c } }
package Itself { sub FREEZE ($s, $f) { $s }                               sub THAW ($c, $f, @a) { bless {}, $c } }
package main;

# Arrays: their elements as they were when entered, by both encoders
# alike. (A scalar changed in place, as by Swap, is written new by XS,
# which keeps the element itself, and old by PP, which keeps its value.)
for my $class (qw(Grow Clear Undef)) {
    my @docs = map {
        my $e = $_;
        @data = (1, [ bless({}, $class), 'x' ], 'old', { k => 'v' });
        $e->encode(\@data);
    } @enc;
    is($docs[0], $docs[1], "FREEZE of $class changes the array: XS and PP alike");
    my $back = $dec->decode($docs[0]);
    is(scalar @$back, 4, "FREEZE of $class: the array as it was entered");
    is($back->[2], 'old', "FREEZE of $class: the element as it was");
}

{
    @data = (1, [ bless({}, 'Swap'), 'x' ], 'old', { k => 'v' });
    my $back = $dec->decode($enc[0]->encode(\@data));
    my $xs = Steriol::Encoder->backend =~ /XS/;
    is("@$back[0, 2]", $xs ? '1 new' : '1 old', 'FREEZE of Swap: the element itself (XS), its value (PP)');
}

# Hashes: likewise; the order may differ, so compare the decoded keys.
for my $class (qw(Rekey Same Wipe)) {
    for my $e (@enc, Steriol::Encoder->new({ freeze_callbacks => 1, sort_keys => 1 })) {
        %h = (a => 1, b => bless({}, $class), c => [3]);
        my $back = $dec->decode($e->encode(\%h));
        is(join(',', sort keys %$back), 'a,b,c', "FREEZE of $class changes the hash: written as entered (" . ref($e) . ')');
    }
}

# A FREEZE that returns the object itself: an error, the same in both.
my @err = map { my $e = $_; eval { $e->encode([ bless {}, 'Itself' ]) }; $@ =~ s/ at \S+ line \d+\.\n\z//r } @enc;
like($err[0], qr/\ASteriol: a FREEZE result refers back to its own object/, 'FREEZE returning itself');
is($err[0], $err[1], 'FREEZE returning itself: XS and PP alike');

# Cyclic weak references.
{
    my $a = { name => 'a' };
    my $b = { name => 'b', a => $a };
    $a->{b} = $b;
    weaken($b->{a});
    my $root = [ $a, $b ];
    my @docs = map { $_->encode($root) } @enc;
    is($docs[0], $docs[1], 'cyclic weak refs: XS and PP alike');
    my $back = $dec->decode($docs[0]);
    ok($back->[0]{b} == $back->[1] && $back->[1]{a} == $back->[0], 'cyclic weak refs: the cycle back');
    ok(isweak($back->[1]{a}) && !isweak($back->[0]{b}), 'cyclic weak refs: the weak one stays weak');
}

# Very deep nesting: a clean error past the limit, both ways.
{
    my $deep = 1;
    $deep = [$deep] for 1 .. 20_000;
    for my $e (@enc) {
        eval { $e->encode($deep) };
        like($@, qr/\ASteriol: .*max_recursion_depth/, 'too deep to encode: an error (' . ref($e) . ')');
    }
    my $doc = Steriol::Encoder->new({ max_recursion_depth => 30_000 })->encode($deep);
    eval { $dec->decode($doc) };
    like($@, qr/\ASteriol: .*max_recursion_depth/, 'too deep to decode: an error');
}

# Magic is read once: a tied scalar, array and hash.
package CountS { sub TIESCALAR ($c) { bless [0], $c } sub FETCH ($s) { $s->[0]++; 'v' } }
package CountA { sub TIEARRAY ($c) { bless [0], $c } sub FETCH ($s, $i) { $s->[0]++; $i } sub FETCHSIZE ($s) { 3 } }
package CountH {
    sub TIEHASH ($c) { bless [ 0, { a => 1, b => 2 } ], $c }
    sub FETCH ($s, $k) { $s->[0]++; $s->[1]{$k} }
    sub FIRSTKEY ($s) { my @k = sort keys %{ $s->[1] }; $k[0] }
    sub NEXTKEY ($s, $l) { my @k = sort keys %{ $s->[1] }; for my $i (0 .. $#k - 1) { return $k[ $i + 1 ] if $k[$i] eq $l } undef }
    sub EXISTS ($s, $k) { exists $s->[1]{$k} }
    sub SCALAR ($s) { scalar %{ $s->[1] } }
}
package main;
for my $e (@enc) {
    my $n = ref $e;
    my $ts = tie my $sv, 'CountS';
    my $ta = tie my @av, 'CountA';
    my $th = tie my %hv, 'CountH';
    my $back = $dec->decode($e->encode([ $sv, \@av, \%hv ]));
    is($ts->[0], 1, "tied scalar read once ($n)");
    is($ta->[0], 3, "tied array: each element read once ($n)");
    is($th->[0], 2, "tied hash: each value read once ($n)");
    is_deeply($back, [ 'v', [ 0, 1, 2 ], { a => 1, b => 2 } ], "tied values decoded ($n)");
}

# A caller's each() on a hash goes on where it was, on both backends: a
# magical hash (%ENV), a restricted one with deleted keys, a tied one
# (Tie::StdHash keeps its place in its own hash), and a plain one with a
# key Perl stored as Latin-1 from text (which the PP code reads with
# keys()); also when the current entry was deleted before encoding.
{
    require Hash::Util;
    require Tie::Hash;
    my @ec = ([ default => $enc[0] ], [ PP => $enc[1] ],
        [ 'default, canonical' => Steriol::Encoder->new({ canonical => 1 }) ],
        [ 'PP, canonical' => Steriol::Encoder::PP->new({ canonical => 1 }) ]);
    local %ENV = map { ($_ => 1) } 'a' .. 'j';
    my %r = map { ($_ => 1) } 'a' .. 'l';
    Hash::Util::lock_keys(%r);
    delete @r{qw(k l)};
    tie my %t, 'Tie::StdHash';
    %t = map { ($_ => [$_]) } 'a' .. 'j';
    my $l1 = "\xe9";
    utf8::upgrade($l1);
    my %l = map { ($_ => 1) } 'a' .. 'i', $l1;
    for my $c ([ '%ENV' => \%ENV ], [ restricted => \%r ], [ tied => \%t ], [ 'a Latin-1 key' => \%l ]) {
        my ($name, $h) = @$c;
        for my $ec (@ec) {
            my ($en, $e) = @$ec;
            my ($n, @seen) = (0);
            keys %$h;
            while (my ($k) = each %$h) {
                push @seen, $k;
                last if ++$n > 30;
                $e->encode($h);
            }
            is(join(',', sort @seen), join(',', sort keys %$h), "each() goes on: $name ($en)");
        }
    }
    for my $ec (@ec[0, 1]) {
        my ($en, $e) = @$ec;
        local %ENV = map { ($_ => 1) } 'a' .. 'j';
        my $n = 0;
        keys %ENV;
        while (my ($k) = each %ENV) {
            last if ++$n > 30;
            delete $ENV{$k};
            $e->encode(\%ENV);
        }
        is($n, 10, "each() goes on when its entry was deleted before encoding: %ENV ($en)");
    }
}

# One large structure, its bytes pinned (canonical, so the order is fixed).
{
    my %big = map {
        ("key$_" => { id => $_, name => "name $_", tags => [ map { "t$_" } 1 .. $_ % 5 ], ratio => $_ / 4,
                      big => 2**53 + $_, neg => -$_, text => "\x{e9}t\x{e9} $_" })
    } 1 .. 2000;
    my @docs = map { $_->new({ canonical => 1 })->encode(\%big) } 'Steriol::Encoder', 'Steriol::Encoder::PP';
    is($docs[0], $docs[1], 'the large structure: XS and PP alike');
    is(length $docs[0], 142419, 'the large structure: its length');
    is(sha256_hex($docs[0]), '82730ccc1124d92c2eaea8fb54b742f9f21b5d8f9951d0c41e7a29d2b38f0776', 'the large structure: its bytes');
    is_deeply($dec->decode($docs[0]), \%big, 'the large structure: decoded');
}

done_testing;
