#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Scalar::Util qw(refaddr);
use HAMT;

# FREEZE and THAW: each container says how a serialiser is to carry it. The
# protocol is called here directly, as any serialiser calls it, and then
# through Struct::Codec where one that speaks it is installed.

sub err_of {
    my ($code) = @_;
    local $@;
    return eval { $code->(); 1 } ? '' : $@;
}

{
    package My::Map;    our @ISA = ('HAMT::Map');
    package My::Set;    our @ISA = ('HAMT::Set');
    package My::Vector; our @ISA = ('HAMT::Vector');
}

# ---- a map is one hash of its pairs --------------------------------------------
{
    my $m = HAMT::Map->new(a => 1, "caf\x{e9}" => 'latin', "\x{263A}" => 'wide', u => undef);
    my @frozen = $m->FREEZE('Any');
    is(scalar @frozen, 1, 'a map freezes to one value');
    is_deeply($frozen[0], { a => 1, "caf\x{e9}" => 'latin', "\x{263A}" => 'wide', u => undef },
              '...a hash of its pairs');
    $frozen[0]{a} = 'changed';
    is($m->get('a'), 1, '...which is a copy: changing it leaves the map alone');

    my $t = HAMT::Map->THAW('Any', { a => 1, "\x{263A}" => 'wide' });
    isa_ok($t, 'HAMT::Map');
    is($t->count, 2, 'THAW makes a map of the pairs');
    is($t->get("\x{263A}"), 'wide', '...wide keys and all');
    ok($t->equals(HAMT::Map->new(a => 1, "\x{263A}" => 'wide')), '...equal to one built directly');
    is(HAMT::Map->THAW('Any', {})->count, 0, 'an empty hash is an empty map');

    like(err_of(sub { HAMT::Map->THAW('Any', [1, 2]) }), qr/^HAMT::Map::THAW: not a hash reference at /,
         'THAW refuses anything but a hash reference');
    like(err_of(sub { HAMT::Map->THAW('Any', undef) }), qr/^HAMT::Map::THAW: not a hash reference/,
         '...including undef');

    my $sub = My::Map->new(k => 'v');
    is_deeply([ $sub->FREEZE('Any') ], [ { k => 'v' } ], 'a subclass freezes the same way');
    isa_ok(My::Map->THAW('Any', { k => 'v' }), 'My::Map', 'and thaws into its own class');
}

# ---- a set is its members, a vector its values -----------------------------------
{
    my $s = HAMT::Set->new(qw(red green), "\x{263A}");
    is_deeply([ sort $s->FREEZE('Any') ], [ sort qw(red green), "\x{263A}" ], 'a set freezes to its members');
    my $ts = HAMT::Set->THAW('Any', qw(red green red));
    isa_ok($ts, 'HAMT::Set');
    is($ts->count, 2, 'THAW makes a set of them, each once');
    is(HAMT::Set->THAW('Any')->count, 0, 'no members is an empty set');
    isa_ok(My::Set->THAW('Any', 'x'), 'My::Set', 'a subclass thaws into its own class');

    my $v = HAMT::Vector->new(3, undef, 'two', [1]);
    my @values = $v->FREEZE('Any');
    is(scalar @values, 4, 'a vector freezes to its values');
    is_deeply(\@values, [3, undef, 'two', [1]], '...in order');
    my $tv = HAMT::Vector->THAW('Any', 'a', undef, 'c');
    isa_ok($tv, 'HAMT::Vector');
    is_deeply([ $tv->list ], ['a', undef, 'c'], 'THAW makes a vector of them, in order');
    is(HAMT::Vector->THAW('Any')->count, 0, 'no values is an empty vector');
    isa_ok(My::Vector->THAW('Any', 1), 'My::Vector', 'a subclass thaws into its own class');
}

# ---- each is an alias of the method it names, with its own argument count ----------
# FREEZE and THAW are XSUBs sharing the bodies of to_hash, from_hash, members,
# list and new; the original names keep their own counts.
{
    my $m = HAMT::Map->new(a => 1);
    my $s = HAMT::Set->new('a');
    my $v = HAMT::Vector->new(1);
    my @usage = (
        [ sub { $m->FREEZE },                 qr/^Usage: HAMT::Map::FREEZE\(self, serialiser\)/ ],
        [ sub { $m->to_hash('extra') },       qr/^Usage: HAMT::Map::to_hash\(self\)/ ],
        [ sub { HAMT::Map->THAW('Any') },     qr/^Usage: HAMT::Map::THAW\(klass, serialiser, href\)/ ],
        [ sub { HAMT::Map->from_hash },       qr/^Usage: HAMT::Map::from_hash\(klass, href\)/ ],
        [ sub { $s->FREEZE },                 qr/^Usage: HAMT::Set::FREEZE\(self, serialiser\)/ ],
        [ sub { $s->members('extra') },       qr/^Usage: HAMT::Set::members\(self\)/ ],
        [ sub { HAMT::Set::THAW('HAMT::Set') }, qr/^Usage: HAMT::Set::THAW\(klass, serialiser, \.\.\.\)/ ],
        [ sub { $v->FREEZE },                 qr/^Usage: HAMT::Vector::FREEZE\(self, serialiser\)/ ],
        [ sub { $v->list('extra') },          qr/^Usage: HAMT::Vector::list\(self\)/ ],
        [ sub { HAMT::Vector::THAW('HAMT::Vector') }, qr/^Usage: HAMT::Vector::THAW\(klass, serialiser, \.\.\.\)/ ],
    );
    for my $case (@usage) {
        my ($call, $want) = @$case;
        like(err_of($call), $want, "wrong argument count: $want");
    }
    is(scalar $s->FREEZE('Any'), 1, "a set's FREEZE in scalar context is its count, as members is");
    like(err_of(sub { HAMT::Map::FREEZE(bless(\my $x, 'HAMT::Map'), 'Any') }), qr/^HAMT::Map::FREEZE: not a map/,
         'FREEZE names itself when refusing an object that is not a map');
}

# ---- a transient refuses ------------------------------------------------------------
{
    my %open = (
        map    => HAMT::Map->new(a => 1)->transient,
        set    => HAMT::Set->new('a')->transient,
        vector => HAMT::Vector->new(1)->transient,
    );
    for my $kind (sort keys %open) {
        my $class = ref $open{$kind};
        like(err_of(sub { $open{$kind}->FREEZE('Any') }),
             qr/^\Q${class}::FREEZE\E: a transient is not serialised: call persistent first at /,
             "a $kind transient refuses to be frozen");
    }
}

# ---- every class's FREEZE is there, whichever module was loaded ---------------------
# The XS makes a set from a map (key_set) and a transient from any of them, so
# HAMT loads every class's Perl half itself.
{
    my $code = 'use HAMT::Map; '
             . 'print join ",", map { $_->can("FREEZE") ? 1 : 0 } '
             . 'qw(HAMT::Set HAMT::Vector HAMT::Set::Transient)';
    open my $child, '-|', $^X, (map { "-I$_" } @INC), '-e', $code or die "cannot run $^X: $!";
    my $out = do { local $/; <$child> };
    close $child;
    is($out, '1,1,1', 'loading one class gives every class its FREEZE');
}

# ---- through a serialiser ----------------------------------------------------------------
SKIP: {
    my $have = eval { require Struct::Codec; Struct::Codec->VERSION('0.11'); 1 };
    skip 'Struct::Codec 0.11 or later is not installed', 10 unless $have;

    my $set = HAMT::Set->new(qw(a b));
    my $vec = HAMT::Vector->new(1, $set, [2, 3]);
    my $map = My::Map->new(v => $vec, s => $set, n => 7);
    my $bytes = Struct::Codec::struct_encode({ map => $map, again => $map });
    my $out = Struct::Codec::struct_decode($bytes);

    isa_ok($out->{map}, 'My::Map', 'through Struct::Codec a map comes back of its class');
    is($out->{map}->get('n'), 7, '...with its pairs');
    isa_ok($out->{map}->get('v'), 'HAMT::Vector', '...a vector inside it');
    is_deeply($out->{map}->get('v')->get(2), [2, 3], '...with its values');
    ok($out->{map}->get('s')->has('b'), '...and a set');
    is(refaddr($out->{map}), refaddr($out->{again}), 'a map referenced twice is one map');
    is(refaddr($out->{map}->get('s')), refaddr($out->{map}->get('v')->get(1)),
       'a set held in two places is one set');
    my $m2 = $out->{map}->set(n => 8);
    is($out->{map}->get('n'), 7, 'it is a working persistent map: an update leaves it alone');
    is($m2->get('n'), 8, '...and returns the new version');

    like(err_of(sub { Struct::Codec::struct_encode([ $map->transient ]) }),
         qr/HAMT::Map::Transient::FREEZE: a transient is not serialised/,
         'a transient in a structure is refused, not written empty');
}

done_testing;
