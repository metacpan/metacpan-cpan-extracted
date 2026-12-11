use v5.36;
use Test::More;
use Steriol::Decoder;
use Steriol::Encoder;

# Malformed documents: each must be refused with this message, at this
# byte offset, and nothing else may happen.
my $H = "=\xF3tl\x01\x00\x00";    # a Perl-page header
my $R = "=\xF3tl\x01\x04\x00";    # a rud1-page header

my @CASES = (
    [ 'bad magic',            "=Srl\x01\x00\x00\x01",
        'not a Steriol document (bad magic)', 0 ],
    [ 'short document',       "=\xF3t",
        'not a Steriol document (bad magic)', 0 ],
    [ 'protocol version 2',   "=\xF3tl\x02\x00\x00\x01",
        'unsupported Steriol protocol version 2', 4 ],
    [ 'Snappy',               "=\xF3tl\x21\x00\x00\x01",
        'document type 2 (compressed (Snappy)) is not supported by this implementation', 4 ],
    [ 'checksummed',          "=\xF3tl\x81\x00\x00\x01",
        'document type 8 (checksummed) is not supported by this implementation', 4 ],
    [ 'unknown plugin',       "=\xF3tl\x01\x0a\x00\x01",
        'unknown plugin 2 (page byte 0x0a)', 5 ],
    [ 'Perl flags',           "=\xF3tl\x01\x01\x00\x01",
        'the Perl plugin defines no flags yet: page byte 0x01', 5 ],
    [ 'Perl flags 3',         "=\xF3tl\x01\x03\x00\x01",
        'the Perl plugin defines no flags yet: page byte 0x03', 5 ],
    [ 'rud1 mode 1',          "=\xF3tl\x01\x05\x00\x01",
        'rud1 mode 1 (compressed spans) is not supported by this implementation', 5 ],
    [ 'rud1 mode 2',          "=\xF3tl\x01\x06\x00\x01",
        'reserved rud1 mode 2', 5 ],
    [ 'rud1 mode 3',          "=\xF3tl\x01\x07\x00\x01",
        'reserved rud1 mode 3', 5 ],
    [ 'reserved header bits', "=\xF3tl\x01\x00\x01\x02\x01",
        'reserved header bits 0x02 are set', 7 ],
    [ 'suffix past the end',  "=\xF3tl\x01\x00\x05\x01",
        'header suffix size 5 does not fit in the 1 byte left', 6 ],
    [ 'long empty suffix',    "=\xF3tl\x01\x00\x02\x00\x00\x01",
        'header suffix bytes after a bitfield without user data', 8 ],
    [ 'empty body',           $H,
        'empty document body', 7 ],
    [ 'truncated varint',     $H . "\x20",
        'truncated varint', 8 ],
    [ 'truncated varint 2',   $H . "\x20\x80",
        'truncated varint', 8 ],
    [ 'overlong varint',      $H . "\x20\x80\x00",
        'overlong varint', 8 ],
    [ 'overlong varint 2',    $H . "\x20\x81\x80\x00",
        'overlong varint', 8 ],
    [ 'overlong count',       $H . "\x28\x2b\x80\x00",
        'overlong varint', 9 ],
    [ 'bad UTF-8',            $H . "\x27\x02\xc3\x28",
        'invalid UTF-8', 9 ],
    [ 'overlong UTF-8',       $H . "\x27\x02\xc0\x80",
        'invalid UTF-8', 9 ],
    [ 'surrogate UTF-8',      $H . "\x27\x04a\xed\xa0\x80",
        'invalid UTF-8', 10 ],
    [ 'UTF-8 above U+10FFFF', $H . "\x27\x04\xf4\x90\x80\x80",
        'invalid UTF-8', 9 ],
    [ 'cut UTF-8',            $H . "\x27\x01\xe2",
        'invalid UTF-8', 9 ],
    [ 'string past the end',  $H . "\x26\x05ab",
        'string length 5 does not fit in the 2 bytes left', 8 ],
    [ 'short binary past the end', $H . "\x65ab",
        'string of 5 bytes runs past the end', 8 ],
    [ 'array count past the end', $H . "\x28\x2b\x10\x01",
        'array count 16 does not fit in the 1 byte left', 9 ],
    [ 'arrayref past the end', $H . "\x45\x01",
        'array of 5 entries does not fit in the 1 byte left', 7 ],
    [ 'hash count past the end', $H . "\x28\x2a\x05\x61\x01",
        'hash count 5 does not fit in the 2 bytes left', 9 ],
    [ 'double past the end',  $H . "\x23\x00\x00",
        'DOUBLE of 8 bytes runs past the end', 8 ],
    [ 'duplicate key',        $H . "\x52\x61a\x01\x61a\x02",
        'a duplicate hash key \'a\'', 11 ],
    [ 'key not a string',     $H . "\x51\x01\x01",
        'the hash key is not a string', 8 ],
    [ 'trailing bytes',       $H . "\x01\x01",
        'bytes after the root value', 8 ],
    [ 'REFP to nothing',      $H . "\x29\x05",
        'REFP to offset 5, which holds no tracked item', 7 ],
    [ 'REFP to untracked',    $H . "\x42\x01\x29\x02",
        'REFP to offset 2, which holds no tracked item', 9 ],
    [ 'ALIAS at the root',    $H . "\x2e\x01",
        'ALIAS outside an array or hash value', 7 ],
    [ 'ALIAS to a container', $H . "\x28\xab\x01\x2e\x02",
        'ALIAS to offset 2, which is not a value slot', 10 ],
    [ 'COPY of a number',     $H . "\x42\x81\x2f\x02",
        'COPY of offset 2, which holds no string', 9 ],
    [ 'COPY of a COPY',       $H . "\x43\x61a\x2f\x02\x2f\x04",
        'COPY of offset 4, which holds no string', 12 ],
    [ 'ARRAY without REFN',   $H . "\x2b\x00",
        'ARRAY not after REFN', 7 ],
    [ 'rational not reduced', $R . "\x36\x02\x04",
        'the RATIONAL 2/4 is not in lowest terms', 7 ],
    [ 'rational denominator 1', $R . "\x36\x02\x01",
        'the denominator 1 of a RATIONAL is not at least 2', 7 ],
    [ 'rational negative denominator', $R . "\x36\x01\x1f",
        'the denominator of a RATIONAL is not an unsigned integer', 9 ],
    [ 'rational of strings',  $R . "\x36\x61a\x02",
        'the numerator of a RATIONAL is not an integer', 8 ],
    [ 'NEG_VARINT of 0',      $H . "\x3c\x00",
        'NEG_VARINT of 0', 7 ],
    [ 'Perl 0x36',             $H . "\x36\x02\x03",
        'reserved tag RESERVED_0x36', 7 ],
    [ 'Perl 0x37',             $H . "\x37",
        'reserved tag RESERVED_0x37', 7 ],
    [ 'rud1 SPAN in mode 0',   $R . "\x37\x00\x01\x01\x00",
        'SPAN outside a compressed-spans (mode 1) document', 7 ],
    [ 'PACKET_START',         $H . "\x3d",
        'reserved tag PACKET_START', 7 ],
    [ 'unknown EXTEND id',    $H . "\x3e\x05",
        'unknown extended tag id 0x05', 7 ],
    [ 'late DECLARE',         $H . "\x41\x3e\x01\x03\x01\x01\x08",
        'DECLARE after the declaration prefix', 8 ],
    [ 'LONG_DOUBLE undeclared', $H . "\x24" . ("\x00" x 8),
        'LONG_DOUBLE without a LONG_DOUBLE declaration', 7 ],
    [ 'weak with no holder',  $H . "\x41\x30\x28\x2b\x00",
        'a weak reference whose referent nothing else in the document holds', 8 ],
    [ 'double WEAKEN',        $H . "\x28\xaa\x01\x62ee\x30\x30\x29\x02",
        'WEAKEN of a WEAKEN', 13 ],
    [ 'WEAKEN of a number',   $H . "\x30\x01",
        'WEAKEN of something that is not a reference', 7 ],
    [ 'OBJECTV to nothing',   $H . "\x2d\x05\x40",
        'OBJECTV to offset 5, which holds no class name', 7 ],
    [ 'OBJECT of a number',   $H . "\x2c\x61X\x01",
        'OBJECT of class \'X\' applied to something that is not a reference', 7 ],
    [ 'empty class name',     $H . "\x2c\x60\x40",
        'an empty class name', 8 ],
    [ 'no THAW',              $H . "\x32\x63Zzz\x41\x01",
        'class \'Zzz\' has no THAW method', 7 ],
    [ 'frozen not an array',  $H . "\x32\x63Zzz\x01",
        'the frozen data of class \'Zzz\' is not an array reference', 7 ],
    [ 'bad regexp',           $H . "\x31\x61(\x60",
        'invalid regexp pattern: ', 7 ],
    [ 'bad regexp modifiers', $H . "\x31\x61a\x61q",
        'invalid regexp modifiers \'q\'', 7 ],
    [ 'two charsets',         $H . "\x31\x61a\x62ua",
        'invalid regexp modifiers \'ua\'', 7 ],
    [ 'bad v-string',         $H . "\x3e\x26\x03abc",
        'a v-string spelling that is not a Perl v-string literal', 7 ],
    [ 'v-string id mismatch', $H . "\x3e\x27\x06v1.2.3",
        'the v-string id does not match its components', 7 ],
    [ 'tracked immortal',     $H . "\x28\xb9",
        'a tracked immortal', 8 ],
    [ 'deep nesting',         $H . ("\x28" x 20000) . "\x01",
        'nesting deeper than max_recursion_depth (10000)', 10007 ],
    [ 'rud1 reserved tag',    $R . "\x24",
        'reserved tag RESERVED_0x24 on the rud1 page', 7 ],
    [ 'rud1 Perl-only tag',   $R . "\x3b",
        'reserved tag RESERVED_0x3b on the rud1 page', 7 ],
    [ 'rud1 REFN',            $R . "\x28\x01",
        'REFN: the rud1 page has no references', 7 ],
    [ 'rud1 ALIAS',           $R . "\x41\x2e\x01",
        'ALIAS: the rud1 page has no references', 8 ],
    [ 'rud1 track flag',      $R . "\x81",
        'the rud1 page has no tracked items', 7 ],
    [ 'rud1 EXTEND',          $R . "\x3e\xff",
        'no extended tags are defined on the rud1 page', 7 ],
    [ 'rud1 binary key',      $R . "\x51\x61a\x01",
        'the hash key is not a STR_UTF8 string', 8 ],
    [ 'rud1 NaN',             $R . "\x23" . pack('d<', 9**9**9 / 9**9**9),
        'the rud1 page carries no NaN, and its infinities as POS_INF and NEG_INF', 7 ],
    [ 'rud1 infinite DOUBLE', $R . "\x23" . pack('d<', 9**9**9),
        'the rud1 page carries no NaN, and its infinities as POS_INF and NEG_INF', 7 ],
    [ 'EXACT unknown op',     $R . "\x2c\x63\x00",
        'unknown EXACT operation id 99', 7 ],
    [ 'EXACT arity',          $R . "\x2c\x01\x01\x01",
        'arith1.plus takes at least 2 arguments, not 1', 7 ],
    [ 'EXACT bad argument',   $R . "\x2c\x07\x01\x61a",
        'argument 1 of arith1.unary_minus is SHORT_BINARY_1, not an integer, RATIONAL or EXACT', 10 ],
    [ 'EXACT root degree',    $R . "\x2c\x06\x02\x02\x01",
        'the degree of arith1.root is an integer of at least 2', 7 ],
    [ 'TYPED empty name',     $R . "\x2d\x27\x00\x01",
        'an empty type name', 7 ],
    [ 'TYPED binary name',    $R . "\x2d\x63f64\x01",
        'the type name is not a STR_UTF8 string', 8 ],
    [ 'STATE bad origin',     $R . "\x30\x27\x01s\x01\x25\x25",
        'the origin of a STATE is not UNDEF or [file, line, column]', 7 ],
    [ 'PACKED unknown type',  $R . "\x31\x27\x03u12\x00",
        'unknown packed element type \'u12\'', 7 ],
    [ 'PACKED short block',   $R . "\x31\x27\x03u16\x02\x01",
        'packed count 2 does not fit in the 1 byte left', 13 ],
);

my $dec = Steriol::Decoder->new({ validate_utf8 => 1 });    # the UTF-8 cases
for my $c (@CASES) {
    my ($name, $doc, $msg, $offset) = @$c;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $ok = eval { $dec->decode($doc); 1 };
    ok(!$ok, "$name: refused");
    like($@, qr/\ASteriol: \Q$msg\E.* at byte offset $offset at /s, "$name: message and offset");
    is(scalar @warnings, 0, "$name: no warnings");
}

# --- UTF-8 without validate_utf8 ------------------------------------------
# The Perl page checks text strings and hash keys only under validate_utf8
# (as Sereal); names are always checked, and the rud1 page checks always.
{
    my $plain = Steriol::Decoder->new;
    my $s = $plain->decode($H . "\x27\x02\xc3\x28");
    ok(utf8::is_utf8($s) && !utf8::valid($s), 'a malformed text string is kept as it stands');
    utf8::encode(my $b = $s);
    is(unpack('H*', $b), 'c328', 'its bytes');
    my $h = $plain->decode($H . "\x51\x27\x02\xc3\x28\x01");
    is(scalar(keys %$h), 1, 'a malformed hash key is kept');
    for my $c ([ 'class name', $H . "\x2c\x27\x02\xc3\x28\x50", 10 ],
               [ 'regexp pattern', $H . "\x31\x27\x02\xc3\x28\x60", 10 ],
               [ 'COPY class name', $H . "\x42\x27\x02\xc3\x28\x2c\x2f\x02\x50", 10 ],
               [ 'rud1 page', $R . "\x27\x02\xc3\x28", 9 ]) {
        my ($name, $doc, $off) = @$c;
        eval { $plain->decode($doc) };
        like($@, qr/\ASteriol: invalid UTF-8 at byte offset $off at /, "$name: checked without validate_utf8");
    }
    eval { $dec->decode($H . "\x51\x27\x02\xc3\x28\x01") };
    like($@, qr/\ASteriol: invalid UTF-8 at byte offset 10 at /, 'a hash key: checked with validate_utf8');
}

# --- limits ---------------------------------------------------------------
my $nested = "=\xF3tl\x01\x00\x00" . "\x41" x 5 . "\x01";    # [[[[[1]]]]], short forms
ok(eval { Steriol::Decoder->new({ max_recursion_depth => 5 })->decode($nested); 1 }, 'depth 5 is allowed');
eval { Steriol::Decoder->new({ max_recursion_depth => 4 })->decode($nested) };
like($@, qr/\ASteriol: nesting deeper than max_recursion_depth \(4\) at byte offset \d+/, 'decoder depth limit');
# the inner arrays are constants, held twice: REFN ARRAY, two levels each
eval { Steriol::Encoder->new({ max_recursion_depth => 3 })->encode([[[[[1]]]]]) };
like($@, qr/\ASteriol: nesting deeper than max_recursion_depth \(3\) at \$data->\[0\]->\[0\]/, 'encoder depth limit');

my $arr = Steriol::Encoder->new->encode([ 1 .. 20 ]);
ok(eval { Steriol::Decoder->new({ max_num_array_entries => 20 })->decode($arr); 1 }, '20 entries allowed');
eval { Steriol::Decoder->new({ max_num_array_entries => 19 })->decode($arr) };
like($@, qr/\ASteriol: array of 20 entries is larger than max_num_array_entries \(19\) at byte offset 8/, 'array limit');

my $hash = Steriol::Encoder->new->encode({ map { ($_ => 1) } 'a' .. 'e' });
eval { Steriol::Decoder->new({ max_num_hash_entries => 4 })->decode($hash) };
like($@, qr/\ASteriol: hash of 5 entries is larger than max_num_hash_entries \(4\) at byte offset 7/, 'hash limit');

my $str = Steriol::Encoder->new->encode('x' x 100);
ok(eval { Steriol::Decoder->new({ max_string_length => 100 })->decode($str); 1 }, '100 bytes allowed');
eval { Steriol::Decoder->new({ max_string_length => 99 })->decode($str) };
like($@, qr/\ASteriol: string of 100 bytes is longer than max_string_length \(99\) at byte offset 7/, 'string limit');

# --- what a document is -----------------------------------------------------
eval { $dec->decode(undef) };
like($@, qr/\ASteriol: the document is undef/, 'undef');
eval { $dec->decode("=\xF3tl\x01\x00\x00\x{263a}") };
like($@, qr/\ASteriol: the document is not a byte string/, 'wide characters');
my $up = Steriol::Encoder->new->encode([ 1, "\xe9" ]);
utf8::upgrade($up);
is_deeply($dec->decode($up), [ 1, "\xe9" ], 'an upgraded byte string is read as bytes');

done_testing;
