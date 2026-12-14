use 5.010;
use strict;
use warnings;
use ExtUtils::Configure 0.02;

my @src = sort glob 'src/*.c';

# Image::Pixels writes a still picture, and is reached the same way.
# Video::Frames is reached through one header that it installs, which
# ExtUtils::Configure finds. Nothing of it is linked. The harness that has
# no perl in it is given the same place to look.
my %frames = eval { ExtUtils::Configure->flags('Video::Frames') };
my $frames_inc = $frames{INC} // '';

# Whether rows of a frame can be drawn on several threads at once. Where
# they cannot, a frame is drawn on one.
my $pthread = <<'C';
#include <pthread.h>
static void *run(void *with) { return with; }
int main(void) { pthread_t t; pthread_mutex_t m; void *out = 0; pthread_mutex_init(&m, 0); if (pthread_create(&t, 0, run, &m)) return 1; pthread_join(t, &out); pthread_mutex_destroy(&m); return out == 0; }
C
my $threaded = $^O eq 'MSWin32' ? '' : '-pthread';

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
        'Ex::Op'        => '0.03',
        'Image::Pixels' => '0.01',
    },
    EXE_FILES => [ grep { -f } 'bin/kaleidoscope' ],
    XS        => { 'Kaleidoscope.xs' => 'Kaleidoscope.c' },
    INC       => '-I. -Iinclude',
    uses      => [
        { name => 'Video::Frames', version => '0.06', header => 'vidfrm_abi.h' },
        { name => 'Image::Pixels', version => '0.01', header => 'imgpix_abi.h' },
    ],
    objects   => ['src/*.c'],
    config_h  => { file => 'include/kaleid/config.h', guard => 'KALEID_CONFIG_H' },
    probes    => [
        { name => 'pthread', code => $pthread, as => 'perl', os => '!MSWin32', try => [ '', '-lpthread' ],
          define => 'KALEID_HAVE_PTHREAD' },
    ],
    clean     => { FILES => 'ctest/kaleid_ctest$(EXE_EXT)' },
    # The engine with no perl at all: the plain compiler, no perl flags. FORCE,
    # because ctest is also a directory and make would call it up to date.
    # Then the same with Video::Frames' own sources compiled in beside it, so
    # that the harness has a real table and still no perl:
    #     make ctest-frames VIDFRM_SRC=../Video-Frames
    postamble => "ctest : \$(EUC_HEADERS) FORCE\n"
               . "\t\$(CC) -O2 -Wall -Wextra $threaded -Iinclude $frames_inc -o ctest/kaleid_ctest\$(EXE_EXT) "
               . "@src ctest/main.c\n"
               . "\tctest/kaleid_ctest\$(EXE_EXT)\n\n"
               . "ctest-frames : \$(EUC_HEADERS) FORCE\n"
               . "\t\$(CC) -O2 -Wall -Wextra $threaded -DKALEID_WITH_FRAMES -Iinclude -I\$(VIDFRM_SRC)/include "
               . "-o ctest/kaleid_ctest\$(EXE_EXT) @src \$(VIDFRM_SRC)/src/*.c ctest/main.c\n"
               . "\tctest/kaleid_ctest\$(EXE_EXT)\n",
);
