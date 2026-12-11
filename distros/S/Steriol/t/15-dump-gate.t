use v5.36;
use Test::More;
use Steriol::Dump qw(dump_steriol);
use Steriol::Decoder::PP;
use Steriol::Decoder;
use Steriol::Registry qw(PAGE_PERL PAGE_RUD1);

# The dumper as a gate: every tag byte on every page, and every extended
# tag id, gets past the dumper exactly when it gets past the decoders'
# tag dispatch. A tag added to the registry and the decoders but not to
# the dumper fails here as "reserved" or "unknown" in the dump only.

my %page = (perl => PAGE_PERL, rud1 => PAGE_RUD1);
my $unknown = qr/reserved tag|unknown extended tag|no extended tags are defined|page has no references/;

sub verdict ($code) {
    my $out = eval { scalar $code->() } // $@;
    return $out =~ $unknown ? 'unknown' : 'known';
}

for my $name (sort keys %page) {
    my $names = $name eq 'perl' ? \@Steriol::Registry::PERL_TAG_NAME : \@Steriol::Registry::RUD1_TAG_NAME;
    my @bodies = map { [ sprintf('%s 0x%02x', $names->[$_], $_), chr($_) ] } 0 .. 127;
    push @bodies, map { [ sprintf('EXTEND id 0x%02x', $_), "\x3e" . chr($_) ] } 0 .. 255;
    for my $b (@bodies) {
        my ($what, $body) = @$b;
        my $doc = "=\xF3tl\x01" . chr($page{$name}) . "\x00" . $body . ("\x01" x 3) . ("\x00" x 16);
        my $want = verdict(sub { Steriol::Decoder::PP->new->decode($doc) });
        is(verdict(sub { dump_steriol($doc) }), $want, "$name page, $what: the dumper agrees with the PP decoder");
        is(verdict(sub { Steriol::Decoder->new->decode($doc) }), $want, "$name page, $what: the decoders agree");
    }
}

done_testing;
