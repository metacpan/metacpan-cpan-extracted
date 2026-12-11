use v5.36;
use Test::More;
use Steriol::Packed;
use Steriol::Typed;
use Steriol::State;
use Steriol::Bytes;
use Steriol::Hash::Ordered;
use Steriol::Encoder;
use Steriol::Decoder;

# --- Steriol::Packed ------------------------------------------------------------
{
    my %range = (u8 => [ 0, 255 ], i8 => [ -128, 127 ], u16 => [ 0, 65535 ], i16 => [ -32768, 32767 ],
        u32 => [ 0, 4294967295 ], i32 => [ -2147483648, 2147483647 ],
        u64 => [ 0, ~0 ], i64 => [ -9223372036854775807 - 1, 9223372036854775807 ]);
    for my $t (sort keys %range) {
        my ($lo, $hi) = @{ $range{$t} };
        my $p = Steriol::Packed->new($t, $lo, $hi, 0);
        is($p->type, $t, "$t type");
        is($p->count, 3, "$t count");
        is(length $p->bytes, 3 * $p->element_size, "$t size");
        is_deeply([ $p->list ], [ $lo, $hi, 0 ], "$t extremes");
        is_deeply([ Steriol::Packed->from_bytes($t, $p->bytes)->list ], [ $lo, $hi, 0 ], "$t from_bytes");
        eval { Steriol::Packed->new($t, $lo - 1) } if $lo > -9223372036854775807 - 1 && $lo != 0;
        eval { Steriol::Packed->new($t, -1) } if $lo == 0;
        like($@, qr/\ASteriol::Packed: element 0 .* is not an integer in the range of $t/, "$t below range")
            if $lo != -9223372036854775807 - 1;
    }
    eval { Steriol::Packed->new('u8', 256) };
    like($@, qr/not an integer in the range of u8/, 'u8 above range');
    eval { Steriol::Packed->new('i32', 1.5) };
    like($@, qr/not an integer in the range of i32/, 'a fraction for an integer type');
    eval { Steriol::Packed->new('f32', 0.1) };
    like($@, qr/is not exactly representable as f32/, 'f32 refuses what it would round');
    my $f = Steriol::Packed->new('f64', 0.1, -1e300, 9**9**9);
    is_deeply([ $f->list ], [ 0.1, -1e300, 9**9**9 ], 'f64 elements, infinity included');
    eval { Steriol::Packed->new('u12', 1) };
    like($@, qr/unknown element type 'u12'/, 'unknown element type');
    eval { Steriol::Packed->from_bytes('u16', "\x01\x02\x03") };
    like($@, qr/3 bytes are no whole number of u16 elements/, 'odd byte count');
    eval { Steriol::Packed->new('u8', undef) };
    like($@, qr/element 0 is undef/, 'undef element');
    is(Steriol::Packed->new('u8')->count, 0, 'empty packed array');
}

# --- Steriol::Typed, Steriol::State, Steriol::Bytes --------------------------------
{
    my $t = Steriol::Typed->new('u8', 7);
    is($t->type, 'u8', 'typed type');
    is($t->value, 7, 'typed value');
    eval { Steriol::Typed->new('', 1) };
    like($@, qr/\ASteriol::Typed: the type name is a non-empty string/, 'empty type name');

    my $s = Steriol::State->new(name => 'eof', origin => [ 'x.rud', 4, 2 ], message_id => 'E9', data => {});
    is($s->name, 'eof', 'state name');
    is_deeply($s->origin, [ 'x.rud', 4, 2 ], 'state origin');
    is($s->message_id, 'E9', 'state message id');
    is_deeply($s->data, {}, 'state data');
    eval { Steriol::State->new(name => 'x', origin => [ 'f', 1 ]) };
    like($@, qr/\ASteriol::State: origin is undef or \[\$file, \$line, \$column\]/, 'bad origin');
    eval { Steriol::State->new(name => '') };
    like($@, qr/\ASteriol::State: the state name is a non-empty string/, 'empty state name');
    eval { Steriol::State->new(name => 'x', colour => 1) };
    like($@, qr/unknown argument colour/, 'unknown state argument');

    my $b = Steriol::Bytes->new("\x00\xff");
    is($b->bytes, "\x00\xff", 'bytes');
    is($b->length, 2, 'length');
    eval { Steriol::Bytes->new("\x{100}") };
    like($@, qr/\ASteriol::Bytes: not a byte string/, 'characters are not bytes');
}

# --- Steriol::Hash::Ordered -------------------------------------------------------
{
    tie my %h, 'Steriol::Hash::Ordered', c => 1, a => 2;
    $h{b} = 3;
    $h{c} = 4;
    is_deeply([ keys %h ], [qw(c a b)], 'insertion order; a store keeps the place');
    is_deeply([ values %h ], [ 4, 2, 3 ], 'values in order');
    delete $h{a};
    is_deeply([ keys %h ], [qw(c b)], 'delete');
    ok(exists $h{b} && !exists $h{a}, 'exists');
    is(scalar(%h), 2, 'scalar');
    $h{a} = 5;
    is_deeply([ tied(%h)->keys_in_order ], [qw(c b a)], 'a deleted key comes back at the end');
    %h = ();
    is_deeply([ keys %h ], [], 'clear');

    tie my %o, 'Steriol::Hash::Ordered', zz => 1, aa => [2];
    my $dec = Steriol::Decoder->new({ ordered_hashes => 1 });
    my $back = $dec->decode(Steriol::Encoder->new->encode(\%o));
    is_deeply([ keys %$back ], [qw(zz aa)], 'ordered on the Perl page, both ways');
    my $plain = Steriol::Decoder->new->decode(Steriol::Encoder->new({ canonical => 1 })->encode(\%o));
    ok(!tied %$plain, 'the Perl page decodes plain hashes by default');
    is_deeply($plain, { zz => 1, aa => [2] }, 'same content');
    is(Steriol::Encoder->new({ canonical => 1 })->encode(\%o),
       Steriol::Encoder->new({ canonical_refs => 1 })->encode(\%o), 'canonical keeps an ordered hash in its order');
}

done_testing;
