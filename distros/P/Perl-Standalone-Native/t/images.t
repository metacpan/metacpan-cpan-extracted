use v5.24;
use warnings;
use Test::More;
use Compress::Zlib qw(uncompress);
use MIME::Base64 qw(decode_base64);
use lib 't/lib';

my @targets = qw(darwin_amd64 darwin_arm64 freebsd_amd64 freebsd_arm64 linux_amd64 linux_arm linux_arm64 linux_i686 windows_amd64);
for my $target (@targets) {
    for my $prefix (qw(Perl::Standalone::Native::Bridge My::App::Images)) {
        my $module = "$prefix\::$target";
        (my $file = "$module.pm") =~ s{::}{/}g;
        require $file;
        my $image = $module->can('image')->();
        is $image->{target}, $target, "$module target";
        my $bytes = uncompress(decode_base64($image->{data}));
        ok length($bytes), "$module decompresses";
        if ($prefix eq 'My::App::Images') {
            ok index($bytes, 'reverse') >= 0, "$target reverse";
            next;
        }
        ok index($bytes, "Perl::Standalone::Native::_collect\0") >= 0, "$target callback namespace";
        for my $abi (qw(single single_wide multi multi_wide)) {
            ok index($bytes, "bridge_v2_$abi\0") >= 0, "$target $abi";
        }
    }
}
done_testing;
