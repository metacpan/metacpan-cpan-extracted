#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include <stdio.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <time.h>

#ifdef __APPLE__
#define ST_ATIM st_atimespec
#define ST_MTIM st_mtimespec
#define ST_CTIM st_ctimespec
#else
#define ST_ATIM st_atim
#define ST_MTIM st_mtim
#define ST_CTIM st_ctim
#endif

/* Sizes may not fit in Perl integers when these have only 32 bits */

#if IVSIZE < 8
#define newSVsize(x) newSVnv ((NV)(x))
#else
#define newSVsize(x) newSViv ((IV)(x))
#endif

static double t2d (const struct timespec * ts)
{
  return (double)ts->tv_sec + ((double)ts->tv_nsec) / 1000000000;
}

MODULE = File::stat2		PACKAGE = File::stat2

void
_stat2 (path)
      const char * path
    INIT:
      struct stat st;
      char ino[32];
    PPCODE:
      if (stat (path, &st) == 0)
        {
          sprintf (ino, "%llu", (unsigned long long)st.st_ino);
          EXTEND (SP, 13);
          /* Device numbers may use all of the 64 bits (FreeBSD) */
          PUSHs (sv_2mortal (newSVuv (st.st_dev    )));
          PUSHs (sv_2mortal (newSVpv (ino       , 0)));
          PUSHs (sv_2mortal (newSVuv (st.st_mode   )));
          PUSHs (sv_2mortal (newSVuv (st.st_nlink  )));
          PUSHs (sv_2mortal (newSVuv (st.st_uid    )));
          PUSHs (sv_2mortal (newSVuv (st.st_gid    )));
          PUSHs (sv_2mortal (newSViv (st.st_rdev   )));
          PUSHs (sv_2mortal (newSVsize (st.st_size )));
          PUSHs (sv_2mortal (newSVnv (t2d (&st.ST_ATIM))));
          PUSHs (sv_2mortal (newSVnv (t2d (&st.ST_MTIM))));
          PUSHs (sv_2mortal (newSVnv (t2d (&st.ST_CTIM))));
          PUSHs (sv_2mortal (newSViv (st.st_blksize)));
          PUSHs (sv_2mortal (newSVsize (st.st_blocks)));
        }
