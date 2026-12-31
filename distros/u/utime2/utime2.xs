#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include <math.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <fcntl.h>

/* UTIME_NOW comes with utimensat; older systems (eg FreeBSD 9) have only utimes (microseconds) */

#if defined (UTIME_NOW) && defined (AT_FDCWD) && ! defined (UTIME2_USE_UTIMES)
#define UTIME2_UNIT 1000000000
#else
#define UTIME2_UNIT 1000000
#endif

/* Split a time into seconds and a number of units (always positive, even for times before 1970) */

static void split_time (double d, time_t * sec, long * frac)
{
  double s = floor (d);
  long f = (long)floor ((d - s) * UTIME2_UNIT + 0.5);

  if (f >= UTIME2_UNIT)
    {
      f -= UTIME2_UNIT;
      s += 1;
    }

  *sec  = (time_t)s;
  *frac = f;
}

static int set_times (const char * path, double atime, double mtime)
{
  time_t sec[2];
  long frac[2];

  split_time (atime, &sec[0], &frac[0]);
  split_time (mtime, &sec[1], &frac[1]);

  {
#if UTIME2_UNIT == 1000000000
    struct timespec ts[2];
    int i;

    for (i = 0; i < 2; i++)
      {
        ts[i].tv_sec  = sec[i];
        ts[i].tv_nsec = frac[i];
      }

    return utimensat (AT_FDCWD, path, ts, 0) == 0;
#else
    struct timeval tv[2];
    int i;

    for (i = 0; i < 2; i++)
      {
        tv[i].tv_sec  = sec[i];
        tv[i].tv_usec = frac[i];
      }

    return utimes (path, tv) == 0;
#endif
  }
}

MODULE = utime2		PACKAGE = utime2

int
utime2 (atime, mtime, path)
    double atime
    double mtime
    const char * path
  CODE:
    RETVAL = set_times (path, atime, mtime);
  OUTPUT:
    RETVAL
