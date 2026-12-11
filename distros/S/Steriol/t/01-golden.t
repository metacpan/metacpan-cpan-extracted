use v5.36;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Steriol::Test qw(show bin2hex read_hex_file);
use Steriol::Encoder;
use Steriol::Decoder;
use Math::BigInt;
use Math::BigRat;
use Scalar::Util ();
use Steriol::Exact;
use Steriol::Typed;
use Steriol::State;
use Steriol::Packed;
use Steriol::Bytes;
use Steriol::Hash::Ordered;

# Every t/data/*.hex file is a document with the value it was made from:
# the value must encode to exactly these bytes, and the bytes must decode
# to a value of the same shape. A file without a value line holds a
# document the encoders never write (a note says what): it is decoded only.
my @files = sort glob "$FindBin::Bin/data/*.hex";
ok(@files >= 40, scalar(@files) . ' golden files');

for my $file (@files) {
    my ($name) = $file =~ m{([^/]+)\.hex\z};
    my $g = read_hex_file($file);
    my %opt = map { split /\s*=>\s*/ } split /\s*,\s*/, $g->{options} // '';
    if (defined $g->{value}) {
        my $value = eval "use v5.36; use feature 'refaliasing'; no warnings; $g->{value}";
        die "$name: $@" if $@;
        is(bin2hex(Steriol::Encoder->new(\%opt)->encode($value)), bin2hex($g->{doc}), "$name encodes");
    }
    else { ok(defined $g->{note}, "$name: decode only, with a note") }
    my $back = Steriol::Decoder->new->decode($g->{doc});
    is(show($back), $g->{show}, "$name decodes");
}

done_testing;
