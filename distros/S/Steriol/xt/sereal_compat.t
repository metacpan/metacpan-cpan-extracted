#!perl
# Steriol and Sereal side by side. Author test: set STERIOL_SEREAL_DIR to
# a built Sereal Perl tree (the folder holding Encoder/ and Decoder/).
#
# Writing: every case below (the benchmark's data, the Perl-page golden
# structures of maint/make_golden.pl and some more), plain and canonical,
# encoded under format => 'sereal' by each backend, gives exactly the
# bytes of Sereal::Encoder, and Sereal::Decoder reads them back equal.
#
# Reading: every case encoded by Sereal::Encoder at each protocol version
# it writes decodes with each Steriol backend to what Sereal::Decoder
# returns, header data included.
use v5.36;
no warnings 'once';
use feature qw(refaliasing declared_refs);
use Test::More;
use Cwd qw(abs_path);
use Data::Dumper;
use Scalar::Util qw(weaken isweak dualvar reftype refaddr);
$SIG{__WARN__} = sub { warn @_ unless $_[0] =~ /^Deep recursion/ };    # 1000 levels of nesting

my $dir = $ENV{STERIOL_SEREAL_DIR}
    or plan skip_all => 'set STERIOL_SEREAL_DIR to a built Sereal Perl tree';
$dir = abs_path($dir);
-d "$dir/Encoder/blib/arch" && -d "$dir/Decoder/blib/arch"
    or plan skip_all => "$dir is not a built Sereal Perl tree";
unshift @INC, map { ("$dir/$_/blib/lib", "$dir/$_/blib/arch") } qw(Encoder Decoder);
require Sereal::Encoder;
require Sereal::Decoder;
require Steriol::Encoder::PP;
require Steriol::Decoder::PP;
require Math::BigInt; require Math::BigRat; require Math::BigFloat;
require Steriol::Exact; require Steriol::Typed; require Steriol::State;
require Steriol::Packed; require Steriol::Bytes; require Steriol::Hash::Ordered;

my @enc = ([ PP => 'Steriol::Encoder::PP' ]);
push @enc, [ XS => 'Steriol::Encoder::XS' ] if eval { require Steriol::Encoder::XS; 1 };
my @dec = ([ PP => 'Steriol::Decoder::PP' ]);
push @dec, [ XS => 'Steriol::Decoder::XS' ] if eval { require Steriol::Decoder::XS; 1 };
note('Sereal ' . Sereal::Encoder->VERSION . '; backends ' . join ' ', map { $_->[0] } @enc);

package Obj { sub new ($c, $i) { bless { id => $i, name => "object $i", list => [ 1 .. 3 ] }, $c } }
package Frz {
    sub new ($c, $v) { bless { v => $v }, $c }
    sub FREEZE ($s, $ser) { ($ser, $s->{v}) }
    sub THAW ($c, $ser, @a) { bless { ser => $ser, v => $a[1] }, $c }
}
package Frz1 {
    sub new ($c, $v) { bless { v => $v }, $c }
    sub FREEZE ($s, $ser) { $s->{v} }
    sub THAW ($c, $ser, $v) { bless { v => $v }, $c }
}
package main;

# --- the cases: [ name, data, encoder options, header data ] ------------------

my @cases;
{   # the Perl-page golden structures
    open my $g, '<', 'maint/make_golden.pl' or die "maint/make_golden.pl: $!";
    while (<$g>) {
        next unless /^\s*\[ (perl_\w+)\s*=> '(.*?)'(?:, \{ (.*) \})? \],/;
        my ($name, $expr, $opt) = ($1, $2, $3);
        my $v = eval "use v5.36; use feature 'refaliasing'; no warnings; $expr" // die "$name: $@";
        push @cases, [ $name, $v, $opt ? eval("+{ $opt }") : {} ];
    }
    cmp_ok(scalar @cases, '>=', 30, 'the golden Perl-page structures');
}
my $shared = { a => 1, b => [ 1, 2, 3 ] };
my %bench = (    # as in xt/bench.pl
    'small hashes' => [ map { { id => $_, name => "n$_", ok => !!1, ratio => 0.25 } } 1 .. 1000 ],
    'small arrays' => [ map { [ $_, "s$_", 0.5 ] } 1 .. 1000 ],
    'long strings' => [ ("text \x{263a} " x 100_000), ("\xff\x00" x 500_000) ],
    'small ints'   => [ map { $_ % 200 - 100 } 1 .. 10_000 ],
    'deep nesting' => do { my $d = 1; $d = [$d] for 1 .. 1000; $d },
    'shared refs'  => [ map { [ $shared, $shared ] } 1 .. 1000 ],
    'objects'      => [ map { Obj->new($_) } 1 .. 1000 ],
    'large mixed'  => {
        users => [ map { { id => $_, name => "user $_", email => "u$_\@example.org", score => $_ * 1.5,
                           tags => [qw(red green blue)], active => $_ % 2 ? !!1 : !!0, parent => $shared } } 1 .. 5000 ],
        text  => "\x{e9}t\x{e9} " x 10_000,
        blob  => "\x00\x01\x02" x 10_000,
        nums  => [ 1 .. 10_000 ],
    },
);
push @cases, map { [ "bench $_", $bench{$_}, {} ] } sort keys %bench;
our @KEEP;    # held outside the data
push @cases,
    [ 'freeze', [ Frz->new(5), Frz->new(6) ], { freeze_callbacks => 1 } ],
    [ 'freeze one', do { my $f = Frz1->new(7); [ $f, $f, Frz1->new(8) ] }, { freeze_callbacks => 1 } ],
    [ 'regexps', do { my $r = qr/x/; [ $r, $r, qr/y/m, bless(qr/z/, 'Foo'), \$r, qr/\x{263a}+/ ] }, {} ],
    [ 'bigints', do { my $b = Math::BigInt->new(9); [ $b, $b, Math::BigInt->new(2)**70, Math::BigRat->new('1/3') ] }, {} ],
    [ 'weak', do { my $h = {}; my $g = []; push @KEEP, $h, $g; my $d = [ $h, $g, $h, [ $h ], { k => $g } ];
        weaken($_) for @$d[0 .. 2]; weaken($d->[3][0]); weaken($d->[4]{k}); $d }, {} ],
    [ 'weak held', do { my $x = [1]; my $d = [ $x, $x ]; weaken($d->[1]); $d }, {} ],
    [ 'dualvars', [ dualvar(5, '16'), dualvar(5, 'five'), dualvar(1.5, '123456789'), dualvar(0, '0'),
        do { my $x = '123456789'; my $y = $x * 0.5; $x }, do { my $x = '42'; my $y = $x + 0; $x } ], {} ],
    [ 'dedupe', [ ('abcdef') x 3, { abcdef => 1 } ], { dedupe_strings => 1 } ],
    [ 'aliased dedupe', [ ('abcdef') x 3 ], { aliased_dedupe_strings => 1 } ],
    [ 'sort 2', { b => 1, a => 2, ccc => 3 }, { sort_keys => 2 } ],
    [ 'sort 3', { b => 1, a => 2, ccc => 3 }, { sort_keys => 3 } ],
    [ 'no shared keys', [ { a => 1 }, { a => 2 } ], { no_shared_hashkeys => 1 } ],
    [ 'canonical refs', [ [1], { a => 1 } ], { canonical_refs => 1 } ],
    [ 'no bless', [ qr/x/, Obj->new(1) ], { no_bless_objects => 1 } ],
    [ 'undef unknown', [ sub { 1 } ], { undef_unknown => 1 } ],
    [ 'numbers', [ ~0, -1, 2**63, -2**63, 1.5, 0.1, -0.0, 9**9**9, -9**9**9 ], {} ],
    [ 'header', [ 1, 'abc', [2] ], {}, { user => 'data', list => [ 1, 2 ] } ],
    [ 'header shared', do { my $s = [9]; [ $s, $s ] }, {}, do { my $s = [8]; [ $s, $s, 'abcdef' ] } ];

# A string for a decoded value: Dumper's (sharing included), with the weak
# references listed.
sub show ($v) {
    local $Data::Dumper::Indent = 0;
    local $Data::Dumper::Sortkeys = 1;
    local $Data::Dumper::Useqq = 1;
    my @weak;
    my %seen;
    my $walk;
    $walk = sub ($x, $path) {
        return unless ref $x;
        return if $seen{ refaddr $x }++;
        my $t = reftype $x;
        my @kids = $t eq 'ARRAY' ? map { [ \$x->[$_], "[$_]" ] } 0 .. $#$x
                 : $t eq 'HASH'  ? map { [ \$x->{$_}, "{$_}" ] } sort keys %$x
                 : $t eq 'SCALAR' || $t eq 'REF' ? [ $x, '$' ] : ();
        for (@kids) {
            my ($slot, $p) = @$_;
            push @weak, "$path$p" if ref $$slot && isweak($$slot);
            $walk->($$slot, "$path$p");
        }
    };
    $walk->($v, '');
    return Dumper($v) . (@weak ? " weak: @weak" : '');
}

# --- writing ------------------------------------------------------------------

for my $c (@cases) {
    my ($name, $data, $opt, @h) = @$c;
    for my $o ([ plain => $opt ], [ canonical => { %$opt, canonical => 1 } ]) {
        my ($oname, $eo) = @$o;
        my $want = Sereal::Encoder->new($eo)->encode($data, @h);
        for my $e (@enc) {
            my ($b, $class) = @$e;
            my $got = $class->new({ %$eo, format => 'sereal' })->encode($data, @h);
            ok($got eq $want, "write $b $oname: $name") or diag(
                'sereal  ' . substr(unpack('H*', $want), 0, 200) . "\nsteriol " . substr(unpack('H*', $got), 0, 200));
        }
        next if $name =~ /freeze|undef unknown|no bless|weak|dualvars/;    # these do not come back as they went
        my $back = Sereal::Decoder->new->decode($want);
        is_deeply($back, $data, "Sereal::Decoder reads $oname: $name");
    }
}

# --- reading ------------------------------------------------------------------

# Not compared: an unblessed regexp (no_bless_objects), which Sereal::Decoder
# gives as a bare REGEXP reference and Steriol as a qr// (a Regexp).
for my $c (@cases) {
    my ($name, $data, $opt, @h) = @$c;
    next if $name eq 'no bless';
    for my $pv (1 .. 7) {
        my $doc = eval { Sereal::Encoder->new({ %$opt, protocol_version => $pv })->encode($data, $pv >= 2 ? @h : ()) }
            // next;    # what this protocol version cannot carry
        my $want  = show(Sereal::Decoder->new->decode($doc));
        my $wantH = $pv >= 2 && @h ? show(Sereal::Decoder->new->decode_only_header($doc)) : undef;
        for my $d (@dec) {
            my ($b, $class) = @$d;
            my ($got, $hdr) = eval { $class->new->decode_with_header($doc) };
            is($@ ? "ERROR $@" : show($got), $want, "read v$pv $b: $name");
            is(show($hdr), $wantH, "read v$pv $b header: $name") if defined $wantH;
        }
    }
}

# the decoder options both have, on the newest protocol
for my $dopt ({ no_bless_objects => 1 }, { validate_utf8 => 1 }, { set_readonly => 1 }) {
    my $doc  = Sereal::Encoder->new->encode([ Obj->new(1), $dopt->{no_bless_objects} ? () : qr/x/, "\x{263a}", { k => [1] } ]);
    my $want = show(Sereal::Decoder->new($dopt)->decode($doc));
    for my $d (@dec) {
        my ($b, $class) = @$d;
        is(show($class->new($dopt)->decode($doc)), $want, "read $b with " . join(',', %$dopt));
    }
}

done_testing;
