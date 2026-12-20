use v5.24;
use warnings;
use Test::More;
use Crypt::MLDSA;
require './t/vectors.pl';

my $manifest = read_json('vendor/manifest.json');
my $info = Crypt::MLDSA->backend_info;
is $_->VERSION, $info->{module_version}, "$_ version"
    for qw(Crypt::MLDSA::PrivateKey Crypt::MLDSA::PublicKey);
is $info->{$_}, $manifest->{$_}, $_ for qw(commit release);
for my $path (sort keys $manifest->{sha256}->%*) {
    open my $fh, '<:raw', "vendor/mldsa-native/$path" or die "$path: $!";
    is Digest::SHA->new(256)->addfile($fh)->hexdigest, $manifest->{sha256}{$path}, $path;
}
done_testing;
