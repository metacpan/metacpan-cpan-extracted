#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use B ();
use Scalar::Util qw(refaddr);
use Struct::Codec qw(struct_encode struct_decode);

# FREEZE AND THAW.
#
# An object whose class has FREEZE is written as what FREEZE returns and comes
# back as what THAW makes of it (the Types::Serialiser protocol). It is how an
# object whose state lives outside perl crosses without its address.

my $HDR = "S1\x08";
sub key { my ($name) = @_; chr(length($name) << 1) . $name }   # a class name as a key
sub rt { struct_decode(struct_encode(@_)) }
sub err_of {
    my ($code) = @_;
    local $@;
    return eval { $code->(); 1 } ? '' : $@;
}
sub rc { B::svref_2object($_[0])->REFCNT }

my (@froze, @thawed);
{
    package Point;
    sub new { my ($class, %a) = @_; bless {%a}, $class }
    sub FREEZE {
        my ($self, $serialiser) = @_;
        push @froze, [ ref $self, $serialiser ];
        return ($self->{x}, $self->{y});
    }
    sub THAW {
        my ($class, $serialiser, @v) = @_;
        push @thawed, [ $class, $serialiser, scalar @v ];
        return $class->new(x => $v[0], y => $v[1], thawed => 1);
    }
    package Point::3D;
    our @ISA = ('Point');
}

# ---- the protocol --------------------------------------------------------------
{
    @froze = @thawed = ();
    my $p = Point->new(x => 3, y => 'four');
    my $bytes = struct_encode($p);
    is_deeply(\@froze, [ [ 'Point', 'Struct::Codec' ] ],
              'FREEZE is called once, on the object, with the serialiser name');
    my $q = struct_decode($bytes);
    is_deeply(\@thawed, [ [ 'Point', 'Struct::Codec', 2 ] ],
              'THAW is called once, on the class, with the name and the values');
    isa_ok($q, 'Point');
    is_deeply({ %$q }, { x => 3, y => 'four', thawed => 1 }, 'and its object is what comes back');

    # only what FREEZE returned went out: the rest of the hash did not
    $p->{secret} = 'not written';
    unlike(struct_encode($p), qr/not written/, 'the referent itself is never read');

    @froze = @thawed = ();
    my $r = rt(Point::3D->new(x => 1, y => 2));
    isa_ok($r, 'Point::3D', 'an inherited FREEZE and THAW');
    is_deeply([ map { $_->[0] } @froze, @thawed ], [ 'Point::3D', 'Point::3D' ],
              'and each is called for the subclass, not the class it was found in');
}

# ---- the bytes -----------------------------------------------------------------
{
    is(struct_encode(Point->new(x => 1, y => 'ab')),
       $HDR . "\x39" . key('Point') . "\x02" . "\x01" . "\x42ab",
       'tag 0x39, the class as a key, the count, then each value as any value is');

    {
        package Empty;
        sub FREEZE { return }
        sub THAW { my ($class) = @_; bless [], $class }
    }
    is(struct_encode(bless({}, 'Empty')), $HDR . "\x39" . key("Empty") . "\x00",
       'a FREEZE that returns nothing writes a count of zero');
    isa_ok(rt(bless({}, 'Empty')), 'Empty', 'and THAW still makes the object');

    my $p = Point->new(x => 1, y => 2);
    is(struct_encode([$p, $p]),
       $HDR . "\x28\x2B\x02" . "\xB9" . key("Point") . "\x02\x01\x02" . "\x2C\x06",
       'shared: the tag carries TRACK and the second reference is a REFP to it');
}

# ---- what FREEZE may return ------------------------------------------------------
{
    package Bag;
    sub FREEZE { @{ $_[0]{list} } }
    sub THAW { my ($class, undef, @list) = @_; bless { list => \@list }, $class }
}
{
    my $shared = [ 'one' ];
    my $nested = Point->new(x => 7, y => 8);
    my @list = (undef, '', 0, -1, 2**40, 1.5, "caf\x{e9}", "\x{263A}", "007",
                { h => [1] }, $shared, $shared, \'scalar', $nested, Bag->new_empty);
    sub Bag::new_empty { bless { list => [] }, 'Bag' }
    my $out = rt(bless { list => \@list }, 'Bag');
    my @got = @{ $out->{list} };
    is(scalar @got, scalar @list, 'every value FREEZE returned is passed to THAW');
    ok(!defined $got[0], '  undef');
    is($got[1], '', '  the empty string');
    is($got[2], 0, '  zero');
    is($got[3], -1, '  a negative');
    is($got[4], 2**40, '  a wide integer');
    is($got[5], 1.5, '  a float');
    is($got[6], "caf\x{e9}", '  a Latin-1 string');
    ok(utf8::is_utf8($got[7]) && $got[7] eq "\x{263A}", '  a character string, flag and all');
    is($got[8], '007', '  a string that looks like a number');
    is_deeply($got[9], { h => [1] }, '  a structure');
    is(refaddr($got[10]), refaddr($got[11]), '  two references to one array, still one');
    is(${ $got[12] }, 'scalar', '  a scalar reference');
    isa_ok($got[13], 'Point', '  another FREEZE object inside');
    ok($got[13]{thawed}, '  thawed in its turn');
    isa_ok($got[14], 'Bag', '  and one with an empty list');
}

# ---- sharing and identity ----------------------------------------------------------
{
    @thawed = ();
    my $p = Point->new(x => 1, y => 2);
    my $out = rt({ a => $p, b => [ $p, { c => $p } ] });
    is(scalar @thawed, 1, 'one object referenced three times is thawed once');
    is(refaddr($out->{a}), refaddr($out->{b}[0]), 'and every reference is to that one object');
    is(refaddr($out->{a}), refaddr($out->{b}[1]{c}), '  all three');
    is(rc($out->{a}), 3, 'which is held exactly three times');

    # shared between the top level and another object's FREEZE values
    my $inner = Point->new(x => 'in', y => 'side');
    my $bag = bless { list => [ $inner, $inner ] }, 'Bag';
    $out = rt([ $inner, $bag, $inner ]);
    is(refaddr($out->[0]), refaddr($out->[1]{list}[0]), 'an object shared into FREEZE values is one object');
    is(refaddr($out->[0]), refaddr($out->[2]), 'and with what follows them');
    is(refaddr($out->[1]{list}[0]), refaddr($out->[1]{list}[1]), 'and within them');
}

# ---- a pointer object that can say how ------------------------------------------------
# t/34's pointer object, refused without FREEZE; with it the address never
# leaves and THAW makes a new handle.
my %registry;
{
    no warnings 'once';
    package Handle;
    my $next = 0x1000;
    sub new {
        my ($class, $name) = @_;
        my $addr = $next++;
        $registry{$addr} = $name;
        return bless \$addr, $class;
    }
    *DESTROY = \&Struct::Codec::import;
    sub FREEZE { my ($self) = @_; return $registry{$$self} }
    sub THAW { my ($class, undef, $name) = @_; return $class->new($name) }
    package Handle::NoHooks;
    sub new { my ($class, $addr) = @_; bless \$addr, $class }
    *DESTROY = \&Struct::Codec::import;
}
{
    my $h = Handle->new('stream one');
    my $bytes = struct_encode({ h => $h });
    unlike($bytes, qr/\Q${\ pack('w', $$h)}\E\z/, 'the address is not in the stream');
    my $out = struct_decode($bytes);
    isa_ok($out->{h}, 'Handle', 'a pointer object with FREEZE and THAW is carried');
    isnt(${ $out->{h} }, $$h, 'as a new handle, not a copy of the address');
    is($registry{ ${ $out->{h} } }, 'stream one', 'that THAW made from what FREEZE said');

    my $stripped = struct_decode(struct_encode({ h => $h }, strip_pointers => 1));
    isa_ok($stripped->{h}, 'Handle', 'strip_pointers leaves one that can say how');

    my $err = err_of(sub { struct_encode(Handle::NoHooks->new(5)) });
    like($err, qr/cannot encode a Handle::NoHooks object that holds a pointer/,
         'one that cannot is refused as before');
}

# ---- a cycle through FREEZE is refused on encode -------------------------------------------
{
    package SelfRef;
    sub FREEZE { return $_[0] }
    sub THAW { bless {}, $_[0] }
    package Parent;
    sub FREEZE { return $_[0]{children} }
    sub THAW { bless { children => $_[2] }, $_[0] }
    package Body;
    # hands back the object's own scalar, as an element of @_
    sub FREEZE { my ($self) = @_; return sub { \@_ }->($$self) }
    sub THAW { my $v = $_[2][0]; bless \$v, $_[0] }
}
{
    my $err = err_of(sub { struct_encode(bless {}, 'SelfRef') });
    like($err, qr/^Struct::Codec: cannot encode a SelfRef object whose FREEZE values refer back to it: THAW could not rebuild the cycle/,
         'a FREEZE that returns its own object is refused by name');

    my $p = bless { children => [] }, 'Parent';
    push @{ $p->{children} }, { parent => $p };
    $err = err_of(sub { struct_encode([$p]) });
    like($err, qr/cannot encode a Parent object whose FREEZE values refer back to it/,
         'and so is one whose values reach it further down');

    my $v = 'body';
    my $b = bless \$v, 'Body';
    $err = err_of(sub { struct_encode($b) });
    like($err, qr/cannot encode a Body object whose FREEZE values refer back to it/,
         'and one whose values hold its own scalar, in a slot');

    is(rt('next'), 'next', 'a refusal leaves the next call unaffected');

    # once its values are written it is an ordinary shared object again
    my $q = Point->new(x => 1, y => 2);
    my $ok = rt([ $q, bless({ list => [ 'x' ] }, 'Bag'), $q ]);
    is(refaddr($ok->[0]), refaddr($ok->[2]), 'a second reference after the values is no cycle');
}

# ---- which classes say how -----------------------------------------------------------------
{
    package Auto::Only;
    our $AUTOLOAD;
    sub AUTOLOAD { die "AUTOLOAD called for $AUTOLOAD\n" }
    sub DESTROY {}
    package Auto::Declared;
    our $AUTOLOAD;
    sub FREEZE;
    sub THAW;
    sub AUTOLOAD {
        my $name = $AUTOLOAD; $name =~ s/.*:://;
        return 'via autoload' if $name eq 'FREEZE';
        return bless { from => $_[2] }, $_[0] if $name eq 'THAW';
        die "unexpected $name";
    }
    sub DESTROY {}
}
{
    my $o = rt(bless { k => 1 }, 'Auto::Only');
    is_deeply({ %$o }, { k => 1 }, 'AUTOLOAD alone does not make an object FREEZE');
    is(ref $o, 'Auto::Only', '  it is carried as an ordinary object');

    $o = rt(bless { k => 1 }, 'Auto::Declared');
    is_deeply({ %$o }, { from => 'via autoload' }, 'a declared FREEZE and THAW reach AUTOLOAD');

    my $rx = rt(qr/ab+c/i);
    is(ref $rx, 'Regexp', 'a regexp is still a regexp');
    ok('xABBC' =~ $rx, '  and still matches');
}

# ---- a tie object can say how ------------------------------------------------------------
{
    package FrozenTie;
    require Tie::Hash;
    our @ISA = ('Tie::StdHash');
    sub FREEZE { my ($self) = @_; return { %$self } }
    sub THAW { my ($class, undef, $h) = @_; bless {%$h, thawed => 1}, $class }
}
{
    tie my %h, 'FrozenTie';
    $h{a} = 1;
    my $out = rt(\%h);
    isa_ok(tied(%$out), 'FrozenTie', 'a tied hash whose tie object has FREEZE');
    is($out->{a}, 1, 'answers what the thawed tie object holds');
    is($out->{thawed}, 1, 'which THAW made');
}

# ---- FREEZE's values live until the encode is done -------------------------------------------
# The seen table is keyed by address, so FREEZE's values must live until the
# encode ends: freed early, the next FREEZE's fresh arrays reuse their
# addresses and are written as references to another object's.
{
    package Fresh;
    sub FREEZE { my @a = map { [ $_[0]{id}, $_ ] } 1 .. 4; return (@a, @a) }
    sub THAW { my ($class, undef, @v) = @_; bless { v => \@v }, $class }
}
{
    my @objs = map { bless { id => $_ }, 'Fresh' } 1 .. 200;
    my $out = rt(\@objs);
    my $wrong = 0;
    for my $i (0 .. $#objs) {
        $wrong += grep { $_->[0] != $i + 1 } @{ $out->[$i]{v} };
    }
    is($wrong, 0, 'each object gets its own values back, none of another\'s');
    ok(!(grep { refaddr($_->{v}[0]) != refaddr($_->{v}[4]) } @$out), 'and its own sharing among them');
}

# ---- refused on decode --------------------------------------------------------------------
{
    {
        package NoThaw;
        sub FREEZE { 'x' }
    }
    my $bytes = struct_encode([ 1, bless({}, 'NoThaw') ]);
    my $err = err_of(sub { struct_decode($bytes) });
    # the offset is where reading stopped: past the class name
    like($err, qr/^Struct::Codec: NoThaw has no THAW method at byte 15 /,
         'a class with FREEZE and no THAW is refused at its tag');

    # named nowhere in this file, so that only the decoder could create it
    my $missing = $HDR . "\x39" . key("NotLoadedClass") . "\x00";
    $err = err_of(sub { struct_decode($missing) });
    like($err, qr/^Struct::Codec: NotLoadedClass has no THAW method at byte/,
         'so is a class that is not loaded');
    ok(!exists $::{'NotLoadedClass::'}, 'and the decoder did not create it');

    {
        package BadThaw;
        sub FREEZE { 1 }
        sub THAW { return 'not a reference' }
        package DyingThaw;
        sub FREEZE { 1 }
        sub THAW { die "THAW refused\n" }
        package ObjThaw;
        sub FREEZE { 1 }
        sub THAW { die bless { why => 'an object' }, 'ObjThaw::Error' }
    }
    $err = err_of(sub { rt(bless {}, 'BadThaw') });
    like($err, qr/^Struct::Codec: BadThaw->THAW did not return a reference at byte/,
         'a THAW that returns no reference is refused');
    $err = err_of(sub { rt([ 'before', bless({}, 'DyingThaw') ]) });
    is($err, "THAW refused\n", 'a THAW that dies, dies with its own message');
    $err = err_of(sub { rt(bless {}, 'ObjThaw') });
    is(ref $err, 'ObjThaw::Error', 'an exception object comes through as itself');
    is(rt('after'), 'after', 'and the decoder is intact after it');

    {
        package DyingFreeze;
        sub FREEZE { die "FREEZE refused\n" }
    }
    $err = err_of(sub { struct_encode({ a => [ bless {}, 'DyingFreeze' ] }) });
    is($err, "FREEZE refused\n", 'a FREEZE that dies, dies with its own message');
}

# ---- input that lies ------------------------------------------------------------------------
{
    sub dies_with { my ($bytes, $re, $name) = @_;
                    like(err_of(sub { struct_decode($bytes) }), $re, $name) }
    dies_with($HDR . "\x39",                 qr/truncated/,          'a frozen tag with no class');
    dies_with($HDR . "\x39\x00\x00",         qr/empty class name/,   'an empty class name');
    dies_with($HDR . "\x39" . key("Point"),        qr/truncated/,          'a class with no count');
    dies_with($HDR . "\x39" . key("Point") . "\x05\x01", qr/truncated/,         'a count past the end');
    dies_with($HDR . "\x39" . key("Point") . "\x02\x01", qr/truncated/,         'a value short');
    dies_with($HDR . "\x39" . key("Point") . "\x01\x01\x01", qr/trailing bytes/, 'bytes after it');
    # offsets count from the first byte of the header, so a tag just after it is 3
    dies_with($HDR . "\xB9" . key("Point") . "\x01\x2C\x03", qr/not thawed yet/,
              'a REFP from inside its own values to a frozen tag');
    dies_with($HDR . "\xB9" . key("Point") . "\x01\x2D\x03", qr/not thawed yet/,
              'an ALIAS likewise');
    dies_with($HDR . "\x28\x2B\x02\xB9" . key("Point") . "\x01\x28\x2B\x01\x2C\x06", qr/not thawed yet/,
              'and one nested below it');
    # the same offset named from after the values is fine
    my $ok = struct_decode($HDR . "\x28\x2B\x02\xB9" . key("Point") . "\x02\x01\x02\x2C\x06");
    is(refaddr($ok->[0]), refaddr($ok->[1]), 'a REFP after the values finds the thawed object');
    # rule 8: an ALIAS may place only a scalar, and a Point is a hash
    dies_with($HDR . "\x28\x2B\x02\xB9" . key("Point") . "\x02\x01\x02\x2D\x06", qr/alias of a container/,
              'an ALIAS of a thawed object whose referent is a hash is refused');
    $ok = struct_decode($HDR . "\x28\x2B\x02\xB9" . key("Handle") . "\x01\x43abc\x2D\x06");
    is(refaddr(\$ok->[1]), refaddr($ok->[0]), 'one whose referent is a scalar puts that scalar in the slot');

    # an ALIAS among the values hands THAW one scalar twice (only a crafted
    # stream has one: FREEZE's values are copies)
    {
        package SameTwice;
        sub THAW { my ($class, undef, @v) = @_; bless { same => \$_[2] == \$_[3] ? 1 : 0, v => [@v] }, $class }
    }
    my $t = struct_decode($HDR . "\x39" . key("SameTwice") . "\x02\x81\x2D\x0F");
    is($t->{same}, 1, 'an ALIAS among FREEZE values hands THAW the one scalar twice');
    is_deeply($t->{v}, [1, 1], '...with its value');
}

# ---- the ABI's encode_to measures a frozen object too ------------------------------------------
{
    my $p = Point->new(x => 1, y => 2);
    my $want = struct_encode($p);
    my ($none, $need) = Struct::Codec::_encode_to($p, 4);
    ok(!defined $none, 'a buffer too small takes nothing');
    is($need, length $want, 'and says what it needed');
    my ($got) = Struct::Codec::_encode_to($p, $need);
    is($got, $want, 'which holds the same bytes');

    is(struct_encode({ b => Point->new(x => { z => 1, a => 2 }, y => 1) }, canonical => 1),
       struct_encode({ b => Point->new(x => { a => 2, z => 1 }, y => 1) }, canonical => 1),
       'canonical orders the hashes among FREEZE\'s values');
}

# ---- references, exactly ----------------------------------------------------------------------
{
    my %destroyed;
    {
        package Counted::Obj;
        sub FREEZE { ($_[0]{n}) }
        sub THAW { bless { n => $_[2] }, $_[0] }
        sub DESTROY { $destroyed{ $_[0]{n} }++ }
    }
    {
        my $o = bless { n => 'orig' }, 'Counted::Obj';
        is(rc($o), 1, 'the original is held once');
        my $bytes = struct_encode([$o, $o]);
        is(rc($o), 1, 'and still once after FREEZE was handed it');
        my $d = struct_decode($bytes);
        is(rc($d->[0]), 2, 'the thawed object is held by its two slots');
        undef $d;
        is($destroyed{orig}, 1, 'and freed with them, exactly once');
    }
    is($destroyed{orig}, 2, 'as is the original with its scope');

    %destroyed = ();
    my $err = err_of(sub { rt([ bless({ n => 'a' }, 'Counted::Obj'), bless({}, 'BadThaw') ]) });
    like($err, qr/did not return a reference/, 'a decode that croaks after a THAW');
    is($destroyed{a}, 2, 'frees what that THAW made, and the original');
}

# ---- a real one: HAMT ---------------------------------------------------------------------------
# HAMT keeps its trie in magic no serialiser can copy, and from 0.05 its
# classes have FREEZE and THAW of their own.
SKIP: {
    my $have = eval { require HAMT; HAMT->VERSION('0.05'); 1 };
    skip 'HAMT 0.05 or later is not installed', 8 unless $have;

    my $set = HAMT::Set->new(qw(red green));
    my $vec = HAMT::Vector->new(1, [2, 3], $set);
    my $map = HAMT::Map->new(n => 1, v => $vec, s => $set);
    my $out = rt({ map => $map, again => $map, set => $set });

    isa_ok($out->{map}, 'HAMT::Map');
    is($out->{map}->get('n'), 1, 'a map comes back and answers');
    is($out->{map}->get('v')->get(1)->[1], 3, 'a vector in it, with its array');
    ok($out->{map}->get('s')->has('green'), 'a set in it');
    is(refaddr($out->{map}), refaddr($out->{again}), 'one map referenced twice is one map');
    is(refaddr($out->{set}), refaddr($out->{map}->get('s')), 'and one set shared in and out of it');
    my $m2 = $out->{map}->set(n => 2);
    is($out->{map}->get('n'), 1, 'it is a working persistent map: an update leaves it as it was');
    is($m2->get('n'), 2, '  and returns the new version');
}

done_testing;
