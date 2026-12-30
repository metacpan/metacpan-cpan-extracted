use v5.24;
use warnings;
use Test::More;
use Compress::Zlib qw(uncompress);
use Digest::SHA qw(sha256_hex);
use MIME::Base64 qw(decode_base64);
use Perl::Pure::Native::Bridge ();
use lib 't/lib';
use My::App::Images ();

my $images = Perl::Pure::Native::Bridge::images();
my @targets = qw(darwin-amd64 darwin-arm64 freebsd-amd64 freebsd-arm64 linux-amd64 linux-arm linux-arm64 linux-i686 windows-amd64);
is_deeply [sort keys %$images], \@targets, 'all supported bridges are packaged';
is_deeply [sort keys %{My::App::Images::images()}], \@targets, 'all reverse test images are packaged';
for my $target (@targets) {
    my ($digest, $data) = @{$images->{$target}};
    my $image = uncompress(decode_base64($data));
    is sha256_hex($image), $digest, "$target digest";
    for my $abi (qw(single single_wide multi multi_wide)) {
        like $image, qr/bridge_v1_${abi}\0/, "$target $abi";
    }
}
done_testing;
