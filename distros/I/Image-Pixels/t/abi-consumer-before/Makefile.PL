use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::Depends;

# The consumer of t/abi-consumer as it was before the table grew, with the
# header it was written against beside it. It is built against that copy and
# not against the header that is installed, which is what an extension built
# last month is on the day Image::Pixels moves on. t/61-abi-before.t builds
# it and loads it. It is never installed.
#
# ExtUtils::Depends is still asked, as the consumer always asked it, and
# what it answers is kept. The directory this file is in goes before it, so
# that the header found is the one here.
my $pkg  = ExtUtils::Depends->new('ImgpixConsumer', 'Image::Pixels');
my %vars = $pkg->get_makefile_vars;
$vars{INC} = '-I. ' . ($vars{INC} // '');

WriteMakefile(
    NAME    => 'ImgpixConsumer',
    VERSION => '0.01',
    %vars,
);
