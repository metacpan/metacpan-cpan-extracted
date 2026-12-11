use v5.36;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use File::Temp ();
use Scalar::Util qw(refaddr);
use Steriol::Encoder;
use Steriol::Decoder;
use Steriol::Sint;
use Steriol::Test qw(show);

# The options and methods Steriol shares with Sereal, on both backends.

diag('backends: ' . Steriol::Encoder->backend . ', ' . Steriol::Decoder->backend);

sub enc { Steriol::Encoder->new($_[0])->encode($_[1]) }    # no copy: copies hold the data twice
sub keys_of ($doc) {
    my $h = Steriol::Decoder->new({ ordered_hashes => 1 })->decode($doc);
    return join ',', (tied %$h)->keys_in_order;
}

# --- sort_keys and canonical -----------------------------------------------
my %h = (z => 1, aa => 2, b => 3, ccc => 4);
is(keys_of(enc({ sort_keys => 1 }, \%h)), 'b,z,aa,ccc', 'sort_keys 1: by length, then bytes');
is(keys_of(enc({ sort_keys => 2 }, \%h)), 'aa,b,ccc,z', 'sort_keys 2: cmp');
is(keys_of(enc({ sort_keys => 3 }, \%h)), 'z,ccc,b,aa', 'sort_keys 3: reverse cmp');
is(keys_of(enc({ canonical => 1 }, \%h)), 'b,z,aa,ccc', 'canonical sorts as sort_keys 1, as in Sereal');
my %u = ("\x{e9}" => 1, "\x{100}" => 2, 'e' => 3);
is(keys_of(enc({ sort_keys => 2 }, \%u)), "e,\x{e9},\x{100}", 'sort_keys 2 compares characters');
is(keys_of(enc({ sort_keys => 1 }, \%u)), "e,\x{e9},\x{100}", 'sort_keys 1 compares bytes, text as UTF-8');
eval { Steriol::Encoder->new({ sort_keys => 4 }) };
like($@, qr/\ASteriol: sort_keys is 0, 1, 2 or 3/, 'sort_keys range');

# --- canonical_refs ----------------------------------------------------------
is(unpack('H*', substr(enc({}, [1]), 7)), '4101', 'ARRAYREF_1 by default');
is(unpack('H*', substr(enc({ canonical_refs => 1 }, [1]), 7)), '282b0101', 'canonical_refs: REFN ARRAY');
is(unpack('H*', substr(enc({ canonical_refs => 1 }, {}), 7)), '282a00', 'canonical_refs: REFN HASH');

# --- dedupe_strings and aliased_dedupe_strings ----------------------------
my @s = ('abcd', 'abcd', 'abc', 'abc');
is(unpack('H*', substr(enc({ dedupe_strings => 1 }, [@s]), 7)), '4464616263642f0263616263636162 63'
    =~ s/ //gr, 'dedupe_strings: a COPY for the second, short strings as they are');
my $back = Steriol::Decoder->new->decode(enc({ aliased_dedupe_strings => 1 }, \@s));
is(refaddr(\$back->[0]), refaddr(\$back->[1]), 'aliased_dedupe_strings: one scalar, aliased');
isnt(refaddr(\$back->[2]), refaddr(\$back->[3]), 'short strings are not aliased');
is(show($back), show(\@s), 'the same values');
my $k = enc({ dedupe_strings => 1 }, [ { name => 'abcd' }, 'name' ]);
is(show(Steriol::Decoder->new->decode($k)), show([ { name => 'abcd' }, 'name' ]), 'values copy keys');

# --- undef_unknown, stringify_unknown, warn_unknown ------------------------
my $code = sub { 1 };
is(show(Steriol::Decoder->new->decode(enc({ undef_unknown => 1 }, [ $code, 1 ]))), '[undef, I1]',
    'undef_unknown');
like(Steriol::Decoder->new->decode(enc({ stringify_unknown => 1 }, [$code]))->[0], qr/\ACODE\(0x[0-9a-f]+\)\z/,
    'stringify_unknown');
{
    my @w;
    local $SIG{__WARN__} = sub { push @w, @_ };
    enc({ undef_unknown => 1, warn_unknown => 1 }, { c => $code });
    is(scalar @w, 1, 'warn_unknown warns');
    like($w[0] // '', qr/\ASteriol: cannot encode a CODE reference at \$data->\{c\}, written as undef/,
        'the warning names the place');
    @w = ();
    enc({ undef_unknown => 1 }, [$code]);
    is(scalar @w, 0, 'silent without warn_unknown');
}
eval { enc({}, [$code]) };
like($@, qr/\ASteriol: cannot encode a CODE reference at \$data->\[0\]/, 'an error by default');
eval { Steriol::Encoder->new({ undef_unknown => 1, stringify_unknown => 1 }) };
like($@, qr/mutually exclusive/, 'undef_unknown and stringify_unknown exclude each other');

# --- no_thaw_objects -----------------------------------------------------------
{
    package My::Frozen;
    sub new ($class, $v) { bless { v => $v }, $class }
    sub FREEZE ($self, $ser) { ($self->{v}, 'x') }
    sub THAW ($class, $ser, $v, $x) { $class->new($v) }
}
my $fdoc = enc({ freeze_callbacks => 1 }, [ My::Frozen->new(7) ]);
is(Steriol::Decoder->new->decode($fdoc)->[0]{v}, 7, 'THAW by default');
my $args = Steriol::Decoder->new({ no_thaw_objects => 1 })->decode($fdoc)->[0];
is(ref $args, 'Steriol::Decoder::THAW_args', 'no_thaw_objects: the FREEZE results');
is(show([@$args]), show([ 7, 'x', 'My::Frozen' ]), 'with the class name last');

# --- set_readonly, set_readonly_scalars --------------------------------------
my $doc = enc({}, { a => [ 1, 2 ], s => 'x' });
my $ro = Steriol::Decoder->new({ set_readonly => 1 })->decode($doc);
ok(!eval { $ro->{a}[0] = 5; 1 }, 'set_readonly: scalars');
ok(!eval { push @{ $ro->{a} }, 3; 1 }, 'set_readonly: arrays');
ok(!eval { $ro->{new} = 1; 1 }, 'set_readonly: hashes');
my $rs = Steriol::Decoder->new({ set_readonly_scalars => 1 })->decode($doc);
ok(!eval { $rs->{s} = 'y'; 1 }, 'set_readonly_scalars: scalars');
ok(eval { push @{ $rs->{a} }, 3; 1 }, 'set_readonly_scalars: arrays stay writable');

# --- offsets, bytes_consumed, incremental ------------------------------------
my ($d1, $d2) = (enc({}, [1]), enc({}, { b => 2 }));
my $dec = Steriol::Decoder->new;
is(show($dec->decode_with_offset("xx$d1$d2", 2)), '[I1]', 'decode_with_offset');
is($dec->bytes_consumed, length $d1, 'bytes_consumed');
is(show($dec->decode_with_offset("xx$d1$d2", 2 + length $d1)), '{B"b" => I2}', 'the next document');
eval { $dec->decode("$d1$d2") };
like($@, qr/bytes after the root value/, 'decode wants one whole document');
my $buf = "$d1$d2";
my $inc = Steriol::Decoder->new({ incremental => 1 });
is(show($inc->decode($buf)), '[I1]', 'incremental: the first document');
is($buf, $d2, 'removed from the input');
is(show($inc->decode($buf)), '{B"b" => I2}', 'the second');
is($buf, '', 'the input is empty');
my $out;
Steriol::Decoder->new->decode($d1, $out);
is(show($out), '[I1]', 'decode into a variable');
my ($dh, $hh) = Steriol::Decoder->new->decode_with_header_and_offset("-" . enc({}, 1), 1);
is($dh, 1, 'decode_with_header_and_offset');

# --- files ---------------------------------------------------------------------
my $tmp  = File::Temp->new;
my $file = $tmp->filename;
Steriol::Encoder->new->encode_to_file($file, [1]);
Steriol::Encoder->new->encode_to_file($file, { b => 2 }, 1);
is(-s $file, length("$d1$d2"), 'encode_to_file appends');
my @all = Steriol::Decoder->new({ incremental => 1 })->decode_from_file($file);
is(show(\@all), show([ [1], { b => 2 } ]), 'decode_from_file: every document, incremental');
Steriol::Encoder->new->encode_to_file($file, [3]);
is(show(Steriol::Decoder->new->decode_from_file($file)), '[I3]', 'decode_from_file');

# --- accepted, reserved -----------------------------------------------------
ok(Steriol::Decoder->new({ max_uncompressed_size => 1000 }), 'max_uncompressed_size is accepted');
ok(Steriol::Encoder->new({ threads => 0 }) && Steriol::Decoder->new({ threads => 'auto' }), 'threads');
eval { Steriol::Encoder->new({ threads => 'many' }) };
like($@, qr/threads is "auto" or a whole number/, 'threads is checked');

# --- Steriol::Sint ---------------------------------------------------------------
my $r1 = Steriol::Encoder->new({ plugin => 'rud1' });
my $sd = Steriol::Decoder->new->decode($r1->encode([ Steriol::Sint->new(5), 5, Steriol::Sint->new(-2) ]));
is(show($sd), '[Steriol::Sint=\I5, I5, Steriol::Sint=\I-2]', 'a sint stays a sint, an int an int');
is($sd->[0] + 1, 6, 'a sint is a number');
is(unpack('H*', $r1->encode($sd)), unpack('H*', $r1->encode([ Steriol::Sint->new(5), 5, Steriol::Sint->new(-2) ])),
    'and encodes as it came');
is(show(Steriol::Decoder->new->decode(enc({}, Steriol::Sint->new(3)))), 'Steriol::Sint=\I3',
    'on the Perl page a Steriol::Sint is an object');
eval { Steriol::Sint->new('x') };
like($@, qr/\ASteriol::Sint: the value is an integer/, 'Steriol::Sint checks its value');

done_testing;
