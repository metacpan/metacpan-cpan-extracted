use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::Depends;

# Another extension that calls Image::Pixels from C, as a stranger would
# write one: it finds imgpix_abi.h through ExtUtils::Depends and is told
# nothing else. t/60-abi.t builds it and loads it. It is never installed, and
# it has no module file: the test loads what is built here by its name.
my $pkg = ExtUtils::Depends->new('ImgpixConsumer', 'Image::Pixels');

WriteMakefile(
    NAME    => 'ImgpixConsumer',
    VERSION => '0.01',
    $pkg->get_makefile_vars,
);
