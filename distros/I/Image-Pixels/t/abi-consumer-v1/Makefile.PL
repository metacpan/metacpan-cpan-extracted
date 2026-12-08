use 5.010;
use strict;
use warnings;
use ExtUtils::Configure;

# The consumer of t/abi-consumer as it was when the table was at version 1
# and had ten members, with the header it was written against beside it. It
# is built against that copy and not against the header that is installed,
# which is what an extension built last month is on the day Image::Pixels
# moves on. t/62-abi-v1.t builds it and loads it. It is never installed.
#
# ExtUtils::Configure is still asked, as a consumer asks it, and what it
# answers is kept. The directory this file is in goes before it, so that
# the header found is the one here.
WriteMakefile(
    NAME    => 'ImgpixConsumer',
    VERSION => '0.01',
    INC     => '-I.',
    uses    => { 'Image::Pixels' => '0.01' },
);
