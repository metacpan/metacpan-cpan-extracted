use v5.36;
use Test::More;
use Steriol::Plugin;
use Steriol::Encoder;
use Steriol::Decoder;
use Steriol::Registry qw(page_name);

# The worked example of Steriol::Plugin, run.
package Geo::Point {
    sub new ($class, $x, $y) { bless [ $x, $y ], $class }
    sub x ($self) { $self->[0] }
    sub y ($self) { $self->[1] }
}

sub geo_encode ($w, $v) {
    if (ref $v eq 'ARRAY') {
        $w->byte(0x02)->varint(scalar @$v);
        geo_encode($w, $_) for @$v;
    }
    elsif (ref $v eq 'Geo::Point') {
        $w->byte(0x01)->zigzag($v->x)->zigzag($v->y);
    }
    else {
        die "Steriol: the geo page has no form for '$v'\n";
    }
}

sub geo_decode ($r) {
    my $at  = $r->pos;
    my $tag = $r->byte;
    if ($tag == 0x01) {
        return Geo::Point->new($r->zigzag, $r->zigzag);
    }
    if ($tag == 0x02) {
        my $n = $r->count('list count', $r->remaining);
        $r->enter($at);
        my @list = map { geo_decode($r) } 1 .. $n;
        $r->leave;
        return \@list;
    }
    $r->fail(sprintf('unknown geo tag 0x%02x', $tag), $at);
}

my $doc0 = "=\xF3tl\x01\xf0\x00\x01\x00\x00";
eval { Steriol::Decoder->new->decode($doc0) };
like($@, qr/\ASteriol: unknown plugin 60 \(page byte 0xf0\) at byte offset 5/, 'an unregistered page is refused');
eval { Steriol::Encoder->new({ plugin => 'geo' }) };
like($@, qr/\ASteriol: unknown plugin 'geo'/, 'an unknown plugin name is refused');

my $p = Steriol::Plugin->register(offset => 0xF0, name => 'geo',
    encode => \&geo_encode, decode => \&geo_decode);
isa_ok($p, 'Steriol::Plugin');
is($p->offset, 0xF0, 'offset');
is($p->name, 'geo', 'name');
is(Steriol::Plugin->by_name('geo'), $p, 'by_name');
is(Steriol::Plugin->by_offset(0xF0), $p, 'by_offset');
is_deeply([ map { $_->name } Steriol::Plugin->plugins ], ['geo'], 'plugins');
is(page_name(0xF0), 'geo', 'page_name knows it');
is(page_name(0x04), 'rud1', 'page_name of rud1');
is(page_name(0x34), 'unassigned 0x34', 'page_name of a free page');
is(page_name(0x33), 'unassigned 0x30 (bits 3)', 'page_name of a byte with bits');
is(page_name(0x05), 'rud1 (mode 1)', 'page_name of a rud1 mode');
is($p->id, 60, 'plugin id');
is(Steriol::Plugin->by_id(60), $p, 'by_id');

my $enc = Steriol::Encoder->new({ plugin => 'geo' });
is($enc->page, 0xF0, 'encoder page');
my $doc = $enc->encode([ Geo::Point->new(3, -4), Geo::Point->new(0, 7) ]);
is(unpack('H*', $doc), '3df3746c01f000' . '0202' . '010607' . '01000e', 'the geo document');
my $back = Steriol::Decoder->new->decode($doc);
is($back->[0]->y, -4, 'decoded');
is(ref $back->[1], 'Geo::Point', 'decoded point');
is(Steriol::Encoder->new({ plugin => 0xF0 })->encode([]), "=\xF3tl\x01\xf0\x00\x02\x00", 'plugin by offset');
my ($d2, $h2) = Steriol::Decoder->new->decode_with_header($enc->encode([], Geo::Point->new(1, 1)));
is($h2->x, 1, 'a header on a plugin page');

eval { $enc->encode('nope') };
like($@, qr/the geo page has no form for 'nope'/, 'the plugin refuses');
eval { Steriol::Decoder->new->decode($doc . "\x01") };
like($@, qr/\ASteriol: bytes after the document body at byte offset 15/, 'trailing bytes on a plugin page');
eval { Steriol::Decoder->new->decode("=\xF3tl\x01\xf0\x00\x02\x05\x01") };
like($@, qr/\ASteriol: list count 5 does not fit in the 1 byte left at byte offset 8/, 'plugin counts are checked');
eval { Steriol::Decoder->new({ max_recursion_depth => 2 })->decode("=\xF3tl\x01\xf0\x00" . ("\x02\x01" x 3) . "\x02\x00") };
like($@, qr/\ASteriol: nesting deeper than max_recursion_depth \(2\)/, 'plugin depth is limited');
eval { Steriol::Decoder->new->decode("=\xF3tl\x01\xf0\x00\x07") };
like($@, qr/\ASteriol: unknown geo tag 0x07 at byte offset 7/, 'plugin errors carry the offset');

my @bad = (
    [ [ offset => 1,    name => 'x' ],   qr/offset is a page byte from 0x08 to 0xFC, a multiple of 4/ ],
    [ [ offset => 256,  name => 'x' ],   qr/offset is a page byte from 0x08 to 0xFC, a multiple of 4/ ],
    [ [ offset => 0xF1, name => 'x' ],   qr/offset is a page byte from 0x08 to 0xFC, a multiple of 4/ ],
    [ [ offset => 4,    name => 'x' ],   qr/offset is a page byte from 0x08 to 0xFC, a multiple of 4/ ],
    [ [ id => 1,        name => 'x' ],   qr/id is a plugin id from 2 to 63/ ],
    [ [ offset => 0xF0, name => 'x' ],   qr/page 0xf0 is taken by geo/ ],
    [ [ offset => 0xF4, name => 'geo' ], qr/name 'geo' is taken/ ],
    [ [ offset => 0xF4, name => 'rud1' ], qr/name 'rud1' is taken/ ],
    [ [ offset => 0xF4, name => 'Geo' ], qr/name is lowercase letters/ ],
    [ [ offset => 0xF4, name => 'x', encode => 1 ], qr/encode is a code ref/ ],
);
for my $b (@bad) {
    my %a = (encode => sub {}, decode => sub {}, @{ $b->[0] });
    eval { Steriol::Plugin->register(%a) };
    like($@, qr/\ASteriol::Plugin: $b->[1]/, "register refuses: $b->[1]");
}
eval { Steriol::Plugin->register(offset => 0xF4, name => 'x', encode => sub {}, decode => sub {}, colour => 1) };
like($@, qr/unknown argument colour/, 'unknown argument');
Steriol::Plugin->unregister('x') if Steriol::Plugin->by_name('x');

Steriol::Plugin->unregister('geo');
ok(!Steriol::Plugin->by_offset(0xF0), 'unregistered');
eval { Steriol::Decoder->new->decode($doc) };
like($@, qr/unknown plugin 60 \(page byte 0xf0\)/, 'its documents are refused again');

# The two low bits of the page byte belong to the plugin.
Steriol::Plugin->register(id => 56, name => 'bits',
    encode => sub ($w, $v) { $w->page_bits($v)->byte($v) },
    decode => sub ($r) { [ $r->page_bits, $r->byte ] });
is(Steriol::Plugin->by_name('bits')->offset, 0xE0, 'register by id');
my $bdoc = Steriol::Encoder->new({ plugin => 'bits' })->encode(2);
is(unpack('H*', $bdoc), '3df3746c01e20002', 'the plugin sets its bits in the page byte');
is_deeply(Steriol::Decoder->new->decode($bdoc), [ 2, 2 ], 'and reads them back');
is_deeply(Steriol::Decoder->new->decode("=\xF3tl\x01\xe3\x00\x03"), [ 3, 3 ], 'any bits are the plugin\'s');
Steriol::Plugin->unregister('bits');

done_testing;
