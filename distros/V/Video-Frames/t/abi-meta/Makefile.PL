use 5.010;
use strict;
use warnings;
use ExtUtils::Configure;

# Another extension that says things of a video from C: it writes a video
# with metadata, reads what a file says, reads a frame's data and amends a
# file, all through the table that vidfrm_abi.h declares. t/61-abi-meta.t
# builds it and loads it. It is never installed.
WriteMakefile(
    NAME    => 'VidfrmMeta',
    VERSION => '0.01',
    uses    => [ { name => 'Video::Frames', version => '0.05', header => 'vidfrm_abi.h' } ],
);
