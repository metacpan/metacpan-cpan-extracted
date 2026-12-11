use v5.36;
use Test::More;
use FindBin;
use File::Spec;

# The front modules pick an XS backend when one loads, unless STERIOL_PP
# is set. A stand-in XS backend in t/fake_xs shows the choice.
my $fake = File::Spec->catdir($FindBin::Bin, 'fake_xs');
my @inc  = map { "-I$_" } grep { !ref } @INC;

sub backend ($pp, @extra) {
    local $ENV{STERIOL_PP} = $pp;
    delete local $ENV{STERIOL_PP} unless defined $pp;
    my $out = qx{"$^X" @extra @inc -MSteriol -e "print Steriol::Encoder->backend, q( ), Steriol::Decoder->backend, q( ), unpack(q(H*), Steriol::encode_steriol([1]))"};
    return $out;
}

is(backend(undef, "-I$fake"), 'Steriol::Encoder::XS Steriol::Decoder::XS 3df3746c0100004101', 'an XS backend is chosen when it loads');
is(backend(1, "-I$fake"), 'Steriol::Encoder::PP Steriol::Decoder::PP 3df3746c0100004101', 'STERIOL_PP=1 forces PP');
like(backend(undef), qr/\ASteriol::Encoder::(?:PP|XS) Steriol::Decoder::(?:PP|XS) 3df3746c0100004101\z/, 'without the stand-in');
done_testing;
