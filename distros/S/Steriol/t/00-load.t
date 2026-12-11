use v5.36;
use FindBin;
use Test::More;

my @modules = qw(
    Steriol Steriol::Encoder Steriol::Decoder Steriol::Encoder::PP Steriol::Decoder::PP
    Steriol::Registry Steriol::Reader Steriol::Writer Steriol::Plugin Steriol::Exact
    Steriol::Packed Steriol::Typed Steriol::State Steriol::Bytes Steriol::Hash::Ordered
    Steriol::Dump
);
use_ok($_) for @modules;
is($_->VERSION, '0.002', "$_ version") for @modules;

# Every module declares the same version, on a line of its own (as PAUSE reads it).
use File::Find ();
my @pm;
File::Find::find({ no_chdir => 1, wanted => sub { push @pm, $_ if /\.pm\z/ } }, "$FindBin::Bin/../lib");
for my $f (sort @pm) {
    open my $fh, "<", $f or die "$f: $!";
    my @v = map { /^our \$VERSION\s*=\s*'([^']+)';$/ ? $1 : () } <$fh>;
    is("@v", $Steriol::VERSION, "version of $f");
}

like(Steriol::Encoder->backend, qr/\ASteriol::Encoder::(?:PP|XS)\z/, 'encoder backend');
like(Steriol::Decoder->backend, qr/\ASteriol::Decoder::(?:PP|XS)\z/, 'decoder backend');
diag('backends: ' . Steriol::Encoder->backend . ', ' . Steriol::Decoder->backend);
is(Steriol::Registry::MAGIC(), "=\xF3tl", 'magic');
is(Steriol::Registry::PROTOCOL_VERSION(), 1, 'protocol version');

done_testing;
