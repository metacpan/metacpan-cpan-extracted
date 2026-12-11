use v5.36;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Scalar::Util qw(weaken);
use Hash::Util ();
no warnings qw(experimental::builtin);
use Steriol::Encoder;
use Steriol::Decoder;
use Steriol::Encoder::PP;
use Steriol::Decoder::PP;
use Steriol::Bytes;
use Steriol::Sint;
use Steriol::Test qw(read_hex_file);

# The XS backend against the reference code: the same documents from the
# same data, the same data from the same documents, the same errors. And
# the C code does the common cases itself, without handing them off.

plan skip_all => 'the XS backend is not in use' unless Steriol::Encoder->backend eq 'Steriol::Encoder::XS';

my $seed = $ENV{STERIOL_FUZZ_SEED} // 20261210;
srand($seed);
note("seed $seed");

my @ints = (0, 1, 15, 16, 127, 128, 255, 256, 65535, 2**31, 2**32, 2**53, 9223372036854775807,
    18446744073709551615, -1, -16, -17, -128, -2**31, -2**53, -9223372036854775807 - 1);
my @floats = (0.5, -0.5, 1.25, 3.141592653589793, 1e300, -1e-300, 2**60 + 0.0, 9**9**9, -9**9**9, 0.1);
# the floats the C code reads itself on the rud1 page: 64-bit numerators and denominators
my @rud1_floats = (0.5, -0.5, 1.25, 3.141592653589793, -9**9**9, 0.1, 2**60 + 0.0);
my @strings = ('', 'a', 'abc', 'abcd', 'hello world', "caf\xe9", "caf\x{e9}x", "\x{263a}\x{1F600}",
    'x' x 40, "\x00\xff" x 20, 'shared string', "text \x{3b1}\x{3b2}\x{3b3}", 'aaaa');
utf8::upgrade(my $up = 'upgraded ascii');
push @strings, $up;

package Fz {
    sub FREEZE ($self, $s) { ($self->{x}, $s) }
    sub THAW ($class, $s, $x, @) { bless { x => $x }, $class }
}

sub rnd_scalar ($floats = \@floats) {
    my $k = int rand 6;
    return $ints[ rand @ints ]                         if $k == 0;
    return $floats->[ rand @$floats ]                   if $k == 1;
    return $strings[ rand @strings ]                   if $k == 2;
    return (undef, !!1, !!0)[ rand 3 ]                 if $k == 3;
    return int(rand 2**40) - 2**39                     if $k == 4;
    return '' . int rand 1000;
}

my @keys = ('a', 'bb', 'key', 'long key', "k\x{e9}y", "\x{263a}key", 'name', 'value', "\xe9t\xe9", 'id');

sub rnd_perl ($depth, $pool) {
    my $k = $depth > 4 ? 0 : int rand 9;
    return rnd_scalar() if $k <= 2;
    if ($k == 3) { return [ map { rnd_perl($depth + 1, $pool) } 1 .. int rand 5 ] }
    if ($k == 4) { return { map { ($keys[ rand @keys ] => rnd_perl($depth + 1, $pool)) } 1 .. int rand 6 } }
    if ($k == 5) {
        my $v = rnd_perl($depth + 1, $pool);
        push @$pool, \$v;
        return \$v;
    }
    if ($k == 6 && @$pool) { return $pool->[ rand @$pool ] }    # shared
    if ($k == 7) {
        my $o = bless { x => rnd_perl($depth + 1, $pool) }, (qw(Foo Bar Foo::Baz Fz))[ rand 4 ];
        push @$pool, $o;
        return $o;
    }
    my $a = [ map { rnd_perl($depth + 1, $pool) } 1 .. 1 + int rand 3 ];
    weaken($a->[0]) if ref $a->[0] && rand() < 0.2;    # weak: held elsewhere, or not
    push @$pool, $a;
    return $a;
}

sub rnd_rud1 ($depth) {
    my $k = $depth > 4 ? int rand 3 : int rand 7;
    return rnd_scalar(\@rud1_floats) if $k == 0;
    return Steriol::Bytes->new("\x00\x01" x int rand 3)   if $k == 1;
    return Steriol::Sint->new(int(rand 2**33) - 2**32)    if $k == 2;
    return [ map { rnd_rud1($depth + 1) } 1 .. int rand 5 ] if $k == 3;
    return { map { ($keys[ rand @keys ] => rnd_rud1($depth + 1)) } 1 .. int rand 6 } if $k == 4;
    return 2**60 + 0.0 if $k == 5;
    return [ rnd_rud1($depth + 1), 1.5, -0.125 ];
}

# An error without the line it was raised at.
sub nl ($e) { $e =~ s/ at \S+ line \d+\.\n\z//r }

# A canonical view of decoded data: the reference encoder with sorted keys.
my $canon_perl = Steriol::Encoder::PP->new({ sort_keys => 1 });
my $canon_rud1 = Steriol::Encoder::PP->new({ sort_keys => 1, plugin => 'rud1' });
sub canon ($page, $v) { unpack 'H*', ($page ? $canon_rud1 : $canon_perl)->encode($v) }

my @perl_opts = ({}, { canonical => 1 }, { sort_keys => 1 }, { sort_keys => 3 }, { dedupe_strings => 1 },
    { canonical_refs => 1 }, { no_shared_hashkeys => 1 }, { no_bless_objects => 1 },
    { dedupe_strings => 1, sort_keys => 2, canonical_refs => 1 }, { aliased_dedupe_strings => 1 },
    { freeze_callbacks => 1 });
my @rud1_opts = ({ plugin => 'rud1' }, { plugin => 'rud1', dedupe_strings => 1 }, { plugin => 'rud1', chunk_size => 4 });

my ($enc_bad, $dec_bad, $n) = (0, 0, 0);
my %pp_dec = (plain => Steriol::Decoder::PP->new, ordered => Steriol::Decoder::PP->new({ ordered_hashes => 1 }));
my %xs_dec = (plain => Steriol::Decoder->new,     ordered => Steriol::Decoder->new({ ordered_hashes => 1 }));

Steriol::XS::reset_stats();
for my $i (1 .. 600) {
    my $rud1 = $i % 3 == 0;
    my $data;
    my @pool;
    if ($rud1) { $data = rnd_rud1(0) }
    else {
        $data = rnd_perl(0, \@pool);
        if ($i % 7 == 0 && ref $data eq 'ARRAY') { push @$data, $data; weaken($data->[-1]) }    # a weak cycle
    }
    for my $o ($rud1 ? @rud1_opts : @perl_opts) {
        my $pp = eval { Steriol::Encoder::PP->new($o)->encode($data) };
        my $pe = nl($@);
        my $xs = eval { Steriol::Encoder->new($o)->encode($data) };
        my $xe = nl($@);
        $n++;
        if (($pp // '') ne ($xs // '') || $pe ne $xe) {
            $enc_bad++;
            diag('encode differs: ' . explain($o) . ' ' . unpack('H*', $pp // '') . " $pe vs " . unpack('H*', $xs // '') . " $xe")
                if $enc_bad <= 5;
            next;
        }
        next unless defined $pp;
        for my $d (qw(plain ordered)) {
            my $pv; eval { $pv = $pp_dec{$d}->decode($pp); 1 } or do { diag("PP decode: $@ " . explain($o) . unpack('H*', $pp)); $dec_bad++; next };
            my $xv = $xs_dec{$d}->decode($pp);
            if (canon($rud1, $pv) ne canon($rud1, $xv)) {
                $dec_bad++;
                diag("decode differs ($d): " . unpack('H*', $pp)) if $dec_bad <= 5;
            }
        }
    }
}
is($enc_bad, 0, "the same documents ($n encodings)");
is($dec_bad, 0, 'the same data');
my ($eh, $ee, $dh, $de) = Steriol::XS::stats();
is($eh, 0, 'the encoder handed nothing off');
is($dh, 0, 'the decoder handed nothing off');
note("errors: encoder $ee, decoder $de");

# Every golden document decodes alike; the C code hands off only what it
# does not do itself.
for my $f (sort glob "$FindBin::Bin/data/*.hex") {
    my $doc = read_hex_file($f)->{doc};
    my $page = ord(substr($doc, 5, 1)) == 4;
    my $pv = eval { $pp_dec{plain}->decode($doc) };
    my $pe = $@;
    my $xv = eval { $xs_dec{plain}->decode($doc) };
    my $xe = $@;
    is(nl($xe), nl($pe), "$f: the same error") if $pe || $xe;
    is(canon($page, $xv), canon($page, $pv), "$f: the same data") unless $pe;
}

# Mutated documents: the same data or the same error, with and without
# validate_utf8 (a malformed string kept: the canonical form may fail to
# encode it, alike for both).
my %pp_val = (plain => Steriol::Decoder::PP->new({ validate_utf8 => 1 }));
my %xs_val = (plain => Steriol::Decoder->new({ validate_utf8 => 1 }));
my @seeds = map { read_hex_file($_)->{doc} } sort glob "$FindBin::Bin/data/*.hex";
my $bad = 0;
for (1 .. 3000) {
    my $doc = $seeds[ rand @seeds ];
    for (1 .. 1 + int rand 3) {
        my $at = 7 + int rand(length($doc) - 7 || 1);
        my $how = int rand 4;
        if    ($how == 0) { substr($doc, $at, 1) = chr(int rand 256) if $at < length $doc }
        elsif ($how == 1) { substr($doc, $at, 0) = chr(int rand 256) }
        elsif ($how == 2) { substr($doc, $at, 1) = '' if $at < length $doc }
        else              { substr($doc, $at) = '' }
    }
    my $page = ord(substr($doc, 5, 1)) == 4;
    local $SIG{__WARN__} = sub { $bad++; diag("warning: @_") };
    for my $dec ([ \%pp_dec, \%xs_dec ], [ \%pp_val, \%xs_val ]) {
        my $pv = eval { $dec->[0]{plain}->decode($doc) };
        my $pe = $@;
        my $xv = eval { $dec->[1]{plain}->decode($doc) };
        my $xe = $@;
        my $same = $pe || $xe ? nl($pe) eq nl($xe)
            : (eval { canon($page, $pv) } // nl($@)) eq (eval { canon($page, $xv) } // nl($@));
        unless ($same) {
            $bad++;
            diag('differs: ' . unpack('H*', $doc) . ": $pe vs $xe") if $bad <= 5;
        }
    }
}
is($bad, 0, 'mutated documents: the same data or the same error');

# Strings long enough for the worker threads, with and without them.
{
    my $long = "\x{263a}abc" x 400_000;
    my $bytes = "\xff\x00" x 1_000_000;
    for my $t (0, 4) {
        my $enc = Steriol::Encoder->new({ threads => $t });
        my $doc = $enc->encode([ $long, $bytes ]);
        is($doc, Steriol::Encoder::PP->new->encode([ $long, $bytes ]), "long strings, threads $t: encoded alike");
        my $back = Steriol::Decoder->new({ threads => $t })->decode($doc);
        ok($back->[0] eq $long && $back->[1] eq $bytes, "long strings, threads $t: decoded");
        my $broken = $doc;
        substr($broken, 7 + 1 + 4 + 600_000, 1) = "\xff";    # inside the text
        my $pe = eval { Steriol::Decoder::PP->new({ validate_utf8 => 1 })->decode($broken); '' } // $@;
        my $xe = eval { Steriol::Decoder->new({ threads => $t, validate_utf8 => 1 })->decode($broken); '' } // $@;
        like($xe, qr/invalid UTF-8/, "long strings, threads $t: invalid UTF-8 found");
        is(nl($xe), nl($pe), "long strings, threads $t: the same error");
        # without validate_utf8 (the Perl page's default) the bytes stand
        my $pb = Steriol::Decoder::PP->new->decode($broken)->[0];
        my $xb = Steriol::Decoder->new({ threads => $t })->decode($broken)->[0];
        ok(utf8::is_utf8($xb) && !utf8::valid($xb), "long strings, threads $t: kept unchecked");
        { use bytes; ok($pb eq $xb, "long strings, threads $t: kept alike") }
    }
}

# Deep nesting, to the default max_recursion_depth: the C stack holds it.
# Each hash is held once, so each is a HASHREF_1: one level of the
# decoder's depth.
{
    my sub deep ($n) {
        my $h = {};
        my $p = $h;
        for (2 .. $n) { $p->{a} = {}; $p = $p->{a} }
        return $h;
    }
    my $h = deep(10000);
    my $doc = Steriol::Encoder->new->encode($h);
    is($doc, Steriol::Encoder::PP->new->encode($h), 'nesting 10000 deep: encoded alike');
    my $back = Steriol::Decoder->new->decode($doc);
    my $n = 0;
    while (ref $back) { $back = $back->{a}; $n++ }
    is($n, 10000, 'nesting 10000 deep: decoded');
    eval { Steriol::Encoder->new->encode(deep(10001)) };
    like($@, qr/\ASteriol: nesting deeper than max_recursion_depth \(10000\)/, 'nesting 10001 deep: refused');
}

# The C code walks a hash's buckets: a caller's each() goes on where it
# was, and a hash that Perl code changes while it is written is an error.
{
    my %h = map { ($_ => 1) } 'a' .. 'j';
    my $n = 0;
    my ($k) = each %h;
    $n++;
    Steriol::Encoder->new->encode(\%h);
    while (my ($k) = each %h) { last if ++$n > 30 }
    is($n, 10, 'each() is not reset by encoding');

    # Through Perl's iterator (a magical or restricted hash, as in Sereal):
    # the caller's place is put back, also a deleted current entry.
    my %r = map { ($_ => 1) } 'a' .. 'l';
    Hash::Util::lock_keys(%r);
    delete @r{qw(k l)};
    local %ENV = map { ($_ => 1) } 'a' .. 'j';
    for my $c ([ restricted => \%r ], [ '%ENV' => \%ENV ]) {
        my ($name, $h) = @$c;
        for my $o ({}, { canonical => 1 }) {
            my ($n, @seen) = (0);
            keys %$h;
            while (my ($k) = each %$h) {
                push @seen, $k;
                last if ++$n > 30;
                Steriol::Encoder->new($o)->encode($h);
            }
            is(join(',', sort @seen), join(',', 'a' .. 'j'), 'each() goes on, ' . $name . (%$o ? ', canonical' : ''));
        }
    }
    {
        my $n = 0;
        keys %ENV;
        while (my ($k) = each %ENV) {
            last if ++$n > 30;
            delete $ENV{$k};
            Steriol::Encoder->new->encode(\%ENV);
        }
        is($n, 10, 'each() goes on when its entry was deleted before encoding (%ENV)');
    }

    package Grow { sub TIESCALAR ($c, $h) { bless [$h], $c } sub FETCH ($s) { $s->[0]{"n$_"} = 1 for 1 .. 100; 1 } }
    my %g = map { ($_ => [$_]) } 'a' .. 'e';
    tie $g{c}, 'Grow', \%g;
    eval { Steriol::Encoder->new->encode(\%g) };
    like($@, qr/\ASteriol: a hash changed while it was written at /, 'a hash grown while written is refused');
    for my $o ({ canonical => 1 }, { sort_keys => 2 }) {
        my %g = map { ($_ => [$_]) } 'a' .. 'e';
        tie $g{c}, 'Grow', \%g;
        eval { Steriol::Encoder->new($o)->encode(\%g) };
        like($@, qr/\ASteriol: a hash changed while it was written at /, 'a hash grown while written is refused, sorted: ' . join('=', %$o));
    }
}

# -0.0 with its sign on both pages: the same bytes, read back as -0.0 by both.
for my $page (qw(perl rud1)) {
    my $o = { plugin => $page };
    my $doc = Steriol::Encoder::PP->new($o)->encode([ -0.0 ]);
    is(Steriol::Encoder->new($o)->encode([ -0.0 ]), $doc, "-0.0 on the $page page: encoded alike");
    for my $d (Steriol::Decoder::PP->new, Steriol::Decoder->new) {
        is(sprintf('%g', $d->decode($doc)->[0]), '-0', "-0.0 on the $page page: read back by " . ref($d));
    }
}

done_testing;
