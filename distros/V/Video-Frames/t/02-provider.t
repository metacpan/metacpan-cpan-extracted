#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use ExtUtils::Configure ();

my $found = eval { ExtUtils::Configure->provider('Video::Frames', no_sibling => 1) };
ok($found, 'a consumer that names Video::Frames finds it')
    or diag $@;
$found ||= {};
my $where = $found->{dir} // '';

ok(length $where, 'it is told where Video::Frames keeps what it gives');
ok(File::Spec->file_name_is_absolute($where), 'as a whole path');
ok(-d $where, 'to a directory that is there');
ok(-f File::Spec->catfile($where, 'Configure.txt'), 'with the record in it');
like($where, qr/Video\W+Frames\W+Install\W?\z/, 'and it is the Install directory of this module');
is_deeply($found->{headers}, ['vidfrm_abi.h'], 'which the record says holds one header');
like({ ExtUtils::Configure->flags('Video::Frames') }->{INC} // '', qr/\A-I/, 'which the consumer is told to search for headers');
is_deeply($found->{requires}, {}, 'and it is sent on to no other dist');

my $header = File::Spec->catfile($where, 'vidfrm_abi.h');
ok(-f $header, 'the header is there');
my $text = '';
if (open my $in, '<', $header) {
    local $/;
    $text = <$in>;
    close $in;
}
my %answer = $text =~ /^#define (VIDFRM_ABI_(?:OK|E_[A-Z]+))\s+(\d+)\b/mg;
is_deeply(\%answer, {
    VIDFRM_ABI_OK         => 0,
    VIDFRM_ABI_E_ARGUMENT => 1,
    VIDFRM_ABI_E_MEMORY   => 2,
    VIDFRM_ABI_E_VIDEO    => 3,
    VIDFRM_ABI_E_FILE     => 4,
    VIDFRM_ABI_E_WRITE    => 5,
    VIDFRM_ABI_E_TERMINAL => 6,
}, 'and its seven answers have the numbers they were given');
is_deeply([ $text =~ /^#\s*include\s+(\S+)/mg ], [ '<stddef.h>', '<stdint.h>' ],
    'it asks for nothing of perl: two headers of the C library and no other');

require Video::Frames;
is($found->{version}, Video::Frames->VERSION, 'the record has the version of the module beside it');
my %said = Video::Frames::_errors();
is(scalar keys %said, Video::Frames::_error_count(), 'the engine has words for each of its answers');
is(Video::Frames::_error_count(), 7, 'and there are seven');

done_testing;
