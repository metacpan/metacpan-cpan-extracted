use 5.010;
use strict;
use warnings;
use ExtUtils::Configure 0.02;

my @src = sort glob 'src/*.c';

# Video::Frames is reached through one header that it installs, which
# ExtUtils::Configure finds. Nothing of it is linked. The harness that has
# no perl in it is given the same place to look.
my %frames = eval { ExtUtils::Configure->flags('Video::Frames') };
my $frames_inc = $frames{INC} // '';

WriteMakefile(
    NAME             => 'Video::Kaleidoscope',
    AUTHOR           => 'LNATION <email@lnation.org>',
    VERSION_FROM     => 'lib/Video/Kaleidoscope.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    TEST_REQUIRES    => {
        'Test::More'          => '0.88',
        'ExtUtils::Configure' => '0.02',
    },
    PREREQ_PM => {
        'Ex::Op' => '0.03',
    },
    EXE_FILES => [ grep { -f } 'bin/kaleidoscope' ],
    XS        => { 'Kaleidoscope.xs' => 'Kaleidoscope.c' },
    INC       => '-I. -Iinclude',
    uses      => [ { name => 'Video::Frames', version => '0.02', header => 'vidfrm_abi.h' } ],
    objects   => ['src/*.c'],
    clean     => { FILES => 'ctest/kaleid_ctest$(EXE_EXT)' },
    # The engine with no perl at all: the plain compiler, no perl flags. FORCE,
    # because ctest is also a directory and make would call it up to date.
    # Then the same with Video::Frames' own sources compiled in beside it, so
    # that the harness has a real table and still no perl:
    #     make ctest-frames VIDFRM_SRC=../Video-Frames
    postamble => "ctest : \$(EUC_HEADERS) FORCE\n"
               . "\t\$(CC) -O2 -Wall -Wextra -Iinclude $frames_inc -o ctest/kaleid_ctest\$(EXE_EXT) "
               . "@src ctest/main.c\n"
               . "\tctest/kaleid_ctest\$(EXE_EXT)\n\n"
               . "ctest-frames : \$(EUC_HEADERS) FORCE\n"
               . "\t\$(CC) -O2 -Wall -Wextra -DKALEID_WITH_FRAMES -Iinclude -I\$(VIDFRM_SRC)/include "
               . "-o ctest/kaleid_ctest\$(EXE_EXT) @src \$(VIDFRM_SRC)/src/*.c ctest/main.c\n"
               . "\tctest/kaleid_ctest\$(EXE_EXT)\n",
);
