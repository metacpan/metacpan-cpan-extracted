#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use ExtUtils::Depends;

# Another extension finds this one through ExtUtils::Depends, which reads the
# Files.pm that is installed beside the built module. That is the first thing
# a consumer's Makefile.PL does, so it is done here at every install.

my $consumer = eval { ExtUtils::Depends->new('ImgpixConsumer', 'Image::Pixels') };
ok($consumer, 'a consumer that names Image::Pixels is made')
    or diag $@;

my $found = eval { ExtUtils::Depends::load('Image::Pixels') } || {};
my $where = $found->{instpath} // '';

ok(length $where, 'it is told where Image::Pixels keeps what it gives');
ok(File::Spec->file_name_is_absolute($where), 'as a whole path');
ok(-d $where, 'to a directory that is there');
ok(-f File::Spec->catfile($where, 'Files.pm'), 'with the Files.pm in it');
like($where, qr/Image\W+Pixels\W+Install\W?\z/, 'and it is the Install directory of this module');
like($found->{inc} // '', qr/\A-I/, 'which the consumer is told to search for headers');
is_deeply($found->{deps}, [], 'and it is sent on to no other dist');

# The one header a consumer compiles against is in that directory, and says
# what the six answers are.
my $header = File::Spec->catfile($where, 'imgpix_abi.h');
ok(-f $header, 'the header is there');
my $text = '';
if (open my $in, '<', $header) {
    local $/;
    $text = <$in>;
    close $in;
}
my %answer = $text =~ /^#define (IMGPIX_ABI_(?:OK|E_[A-Z]+))\s+(\d+)\b/mg;
is_deeply(\%answer, {
    IMGPIX_ABI_OK         => 0,
    IMGPIX_ABI_E_ARGUMENT => 1,
    IMGPIX_ABI_E_MEMORY   => 2,
    IMGPIX_ABI_E_IMAGE    => 3,
    IMGPIX_ABI_E_FILE     => 4,
    IMGPIX_ABI_E_WRITE    => 5,
}, 'and its answers have the numbers they were given');
# What it includes, and not what its own words speak of: they name XSUB.h to
# say what a consumer must watch for.
is_deeply([ $text =~ /^#\s*include\s+(\S+)/mg ], [ '<stddef.h>', '<stdint.h>' ],
    'it asks for nothing of perl: two headers of the C library and no other');

done_testing;
