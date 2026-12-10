#define PERL_EXT_XS_LOG 1
#include <EXTERN.h>
#include <perl.h>
#include <XSUB.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>
#include "logger.h"

/* perl < 5.18 leaves only the private flags set after get magic and in a copy of a magical value */
#define XLOG_IOK(sv) ( SvIOK(sv) || ( SvGMAGICAL(sv) && SvIOKp(sv) ) )
#define XLOG_POK(sv) ( SvPOK(sv) || ( SvGMAGICAL(sv) && SvPOKp(sv) ) )

#ifndef mg_findext /* perl < 5.14 */
static MAGIC *
xlog_mg_findext(const SV *sv, int type, const MGVTBL *vtbl) {
    MAGIC *mg;
    if (SvTYPE(sv) >= SVt_PVMG)
        for (mg = SvMAGIC(sv); mg; mg = mg->mg_moremagic)
            if (mg->mg_type == type && mg->mg_virtual == vtbl) return mg;
    return NULL;
}
#  define mg_findext(sv, type, vtbl) xlog_mg_findext(sv, type, vtbl)
#endif

#ifndef SVfARG /* perl 5.10.0 */
#  define SVfARG(p) ((void *)(p))
#endif

#ifndef croak_sv /* perl < 5.14 */
#  define croak_sv(sv) ( sv_setsv(ERRSV, sv), croak(NULL) )
#endif

/* close and free the logger held by the magic; a second call is a no-op */
static void
xlog_free_logger(MAGIC *mg) {
    MyLogger *mylogger = (MyLogger *) mg->mg_ptr;

    if ( !mylogger ) return;
    if ( mylogger->fhandle )
        fclose( mylogger->fhandle );
    Safefree( mylogger );
    mg->mg_ptr = NULL;
}

/* the referent is being freed: its logger goes with it, whatever its class */
static int
xlog_mg_free(pTHX_ SV *sv, MAGIC *mg) {
    PERL_UNUSED_ARG(sv);
    xlog_free_logger(mg);
    return 0;
}

/* local() on the referent: the temporary value gets no logger (MGf_LOCAL) */
static int
xlog_mg_local(pTHX_ SV *nsv, MAGIC *mg) {
    PERL_UNUSED_ARG(nsv);
    PERL_UNUSED_ARG(mg);
    return 0;
}

/* a new thread's copy holds no logger: CLONE_SKIP is per class, a reblessed object escapes it */
#ifdef USE_ITHREADS
static int
xlog_mg_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param) {
    PERL_UNUSED_ARG(param);
    mg->mg_ptr = NULL;
    return 0;
}
#else
#  define xlog_mg_dup NULL
#endif

/* identifies the magic that carries a MyLogger* on the object's referent */
static MGVTBL xlog_vtbl = { NULL, NULL, NULL, NULL, xlog_mg_free, NULL, xlog_mg_dup, xlog_mg_local };

/* the logger magic on a referent, or NULL: a type below SVt_PVMG has no magic slot to read */
static MAGIC *
xlog_obj_magic(pTHX_ SV *obj) {
    if ( !obj || SvTYPE(obj) < SVt_PVMG ) return NULL;
    return mg_findext( obj, PERL_MAGIC_ext, &xlog_vtbl );
}

/* the magic holding the MyLogger* of an object, or NULL for anything else */
static MAGIC *
xlog_find_magic(pTHX_ SV *self) {
    if ( !self || !SvROK(self) ) return NULL;
    return xlog_obj_magic( aTHX_ SvRV(self) );
}

/* the MyLogger* held by a referent built by new(), else croak */
static MyLogger *
xlog_logger(pTHX_ SV *obj) {
    MAGIC *mg = xlog_obj_magic( aTHX_ obj );
    if ( !mg || !mg->mg_ptr ) croak("not an XS::Logger object");
    return (MyLogger *) mg->mg_ptr;
}

/* the MyLogger* of a live object built by new(), else croak */
static MyLogger *
xlog_self(pTHX_ SV *self) {
    return xlog_logger(aTHX_ SvROK(self) ? SvRV(self) : NULL);
}

/* run get magic on $XS::Logger::PATH_FILE: a FETCH runs here, before any logger lookup */
static void
xlog_fetch_path_file(pTHX) {
    SV *sv = get_sv( "XS::Logger::PATH_FILE", 0 );
    if ( sv ) SvGETMAGIC(sv);
}

/* an option value held for the call and fetched once: a FETCH cannot free it or the hash */
static SV *
xlog_option(pTHX_ HV *opts, const char *key, I32 klen) {
    SV **svp = hv_fetch( opts, key, klen, FALSE );
    SV *val;

    if ( !svp ) return NULL;
    val = sv_2mortal( SvREFCNT_inc_simple_NN(*svp) );
    SvGETMAGIC(val);
    return val;
}

char*
get_default_file_path() {
    char *path;
    SV   *sv = get_sv( "XS::Logger::PATH_FILE", 0 );

    if ( sv && XLOG_POK(sv) ) {
        STRLEN len;
        path = SvPV_nomg( sv, len ); /* fetched by the XSUB before its logger lookup */
        if ( memchr(path, '\0', len) ) /* the C path would end early */
            croak("invalid logfile path: contains NUL");
    } else
        path = (char *) DEFAULT_LOG_FILE; /* fallback to default path */

    return path;
}

char*
_file_path_for_logger(MyLogger *self) {
	if ( strlen(self->filepath) )
		return self->filepath;
	else
		return get_default_file_path();
}

#ifndef O_CLOEXEC
#  define O_CLOEXEC 0
#endif
#ifndef O_NOFOLLOW
#  define O_NOFOLLOW 0
#endif

/* open a log file to append: a symlink is refused, a new file gets 0640 before the umask */
static FILE *
xlog_open(const char *path) {
    FILE *fhandle;
    int fd = open( path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0640 );

    if ( fd < 0 ) return NULL;
    if ( (fhandle = fdopen(fd, "a")) == NULL ) close(fd);
    return fhandle;
}

/* true when a format holds a %n conversion (it would write into an argument) */
static bool
xlog_format_has_n(const char *pat, STRLEN len) {
    const char *p = pat, *end = pat + len;

    while ( (p = (const char *) memchr(p, '%', end - p)) ) {
        /* skip index, flags, vector flag, width, precision and size */
        for ( ++p; p < end && *p && strchr("0123456789$-+ #*.vhlqLVjztIQ", *p); ++p ) ;
        if ( p == end ) break;
        if ( *p++ == 'n' ) return true;
    }
    return false;
}

/* the message as one log line: \n and \r escaped, other C0 controls but \t, DEL and C1 controls
   (U+0080-U+009F in valid UTF-8, bytes 0x80-0x9f otherwise) as \xNN; one trailing \n is dropped */
static SV *
xlog_escape(pTHX_ const char *msg, STRLEN len) {
    static const char hex[] = "0123456789abcdef";
    SV *out;
    char *d;
    STRLEN i;
    bool utf8;

    if ( len && msg[len - 1] == '\n' ) --len;
    if ( len > ( (STRLEN) -1 - 1 ) / 4 ) croak("log message too long");
    utf8 = is_utf8_string( (const U8 *) msg, len );
    out = sv_2mortal( newSV( 4 * len + 1 ) ); /* the worst case: every byte becomes \xNN */
    d = SvPVX(out);
    for ( i = 0; i < len; ++i ) {
        unsigned char c = (unsigned char) msg[i];

        if ( utf8 && c == 0xc2 && i + 1 < len && (unsigned char) msg[i + 1] <= 0x9f )
            c = (unsigned char) msg[++i]; /* a C1 character: C2 80 to C2 9F */
        else if ( c == '\t' || ( c >= 0x20 && c != 0x7f && ( utf8 || c < 0x80 || c > 0x9f ) ) ) {
            *d++ = (char) c;
            continue;
        }
        *d++ = '\\';
        if ( c == '\n' )      *d++ = 'n';
        else if ( c == '\r' ) *d++ = 'r';
        else {
            *d++ = 'x';
            *d++ = hex[c >> 4];
            *d++ = hex[c & 0xf];
        }
    }
    *d = '\0';
    SvCUR_set( out, d - SvPVX(out) );
    SvPOK_on(out);
    return out;
}

/* c internal functions */
void
do_log(MyLogger *mylogger, logLevel level, const char *source, const char *msg, STRLEN len) {
    FILE *fhandle = NULL;
    char *path = NULL;
    SV *sv = NULL;
    /* Get current time */
    time_t t = time(NULL);
    struct tm lt = {0};
    char buf[32];
    bool has_logger_object = true;
    bool hold_lock = false;
    pid_t pid;
    bool quiet = false; /* do not display messages on stderr when quiet mode enabled */

    localtime_r(&t, &lt);

    if ( level == LOG_DISABLE ) /* to move earlier */
        return;

    buf[strftime(buf, sizeof(buf), "%Y-%m-%d %H:%M:%S", &lt)] = '\0';

    pid = getpid();

    /* Note: *mylogger can be a NULL pointer => would fall back to a GV string or a constant from .c to get the filename */
    if ( mylogger ) { /* we got a mylogger pointer */
        path = _file_path_for_logger( mylogger );

        if ( mylogger->pid && mylogger->pid != pid ) {
            if (mylogger->fhandle) fclose(mylogger->fhandle);
            mylogger->fhandle = NULL;
        }
        if ( ! mylogger->fhandle ) {
            if ( (fhandle = xlog_open( path )) == NULL ) /* open in append mode */
                croak("Failed to open file \"%s\"", path);
            mylogger->fhandle = fhandle; /* save the fhandle for future reuse */
            mylogger->pid = pid; /* store the pid which open the file */

            ACQUIRE_LOCK_ONCE(fhandle); /* get a lock before moving to the end */
            fseek(fhandle, 0, SEEK_END);
        }
        fhandle = mylogger->fhandle;
        quiet   = mylogger->quiet;
    } else {
        path = get_default_file_path();
        has_logger_object = false;

        if ( (fhandle = xlog_open( path )) == NULL ) /* open in append mode */
            croak("Failed to open file \"%s\"", path);

        ACQUIRE_LOCK_ONCE(fhandle); /* get a lock before moving to the end */
        fseek(fhandle, 0, SEEK_END);
    }

    if ( fhandle ) {
        int abs_gmtoff = lt.tm_gmtoff >= 0 ? lt.tm_gmtoff : -1 * lt.tm_gmtoff;

        ACQUIRE_LOCK_ONCE(fhandle);

        /* write the message */
        /* header: [timestamp tz] pid LEVEL */
        if ( mylogger && mylogger->use_color ) {
            M_FPRINTF( fhandle, "[%s %s%02d%02d] %s%-5s%s",
                 buf,
                lt.tm_gmtoff >= 0 ? "+" : "-",
                 (int) abs_gmtoff / 3600,
                ( abs_gmtoff % 3600) / 60,
                 LEVEL_COLORS[level], LOG_LEVEL_NAMES[level], END_COLOR
            );
        } else {
            M_FPRINTF( fhandle, "[%s %s%02d%02d] %-5s",
                 buf,
                 lt.tm_gmtoff >= 0 ? "+" : "-",
                 (int) abs_gmtoff / 3600, ( abs_gmtoff % 3600) / 60,
                 LOG_LEVEL_NAMES[level]
            );
        }
        M_FPRINTF( fhandle, " %d [%s] ", (int) pid, source ); /* pid and application name */
        /* the message is already formatted: write its bytes as they are */
        if ( len )
            M_FWRITE( msg, len, fhandle )
        M_FPUTS( "\n", fhandle ); /* the message holds no newline: it is escaped */
        fflush(fhandle); /* write the whole line out while the lock is held */
    }

    RELEASE_LOCK(fhandle); /* only release if acquired before */

    if ( !has_logger_object ) fclose( fhandle );

    return;
}

/* function exposed to the module */
/* maybe a bad idea to use a prefix */
MODULE = XS__Logger    PACKAGE = XS::Logger PREFIX = xlog_
PROTOTYPES: ENABLE

SV*
xlog_new(class, ...)
    SV* class;
PREINIT:
        MyLogger* mylogger;
        MyLogger      opt; /* the options, checked before anything is allocated */
        HV*           opts = NULL;
        SV *obj;
        SV *classname;
        const char *cpv;
        STRLEN clen;
CODE:
{
    /* a private copy of the class name, taken before any option FETCH can change the caller's */
    cpv = SvPV_const( class, clen );
    classname = sv_2mortal( newSVpvn(cpv, clen) );
    if ( SvUTF8(class) ) SvUTF8_on(classname);
    Zero( &opt, 1, MyLogger );

    if( items > 1 ) { /* could also probably use va_start, va_list, ... */
        SV *extra = (SV*) ST(1);

        if ( SvROK(extra) && SvTYPE(SvRV(extra)) == SVt_PVHV )
            opts = (HV*) SvRV( extra );
    }

    /* default (non zero) values */
    opt.use_color = true; /* maybe use a GV from the stash to set the default value */
    if ( opts ) {
        SV *val;

        sv_2mortal( SvREFCNT_inc_simple_NN( (SV *) opts ) ); /* a FETCH can drop the caller's hash */
        if ( (val = xlog_option(aTHX_ opts, STR_WITH_LEN("color"))) ) {
            if (!XLOG_IOK(val)) croak("invalid color option value: should be a boolean 1/0");
            opt.use_color = (bool) SvIV_nomg(val);
        }
        if ( (val = xlog_option(aTHX_ opts, STR_WITH_LEN("level"))) ) {
            if (!XLOG_IOK(val)) croak("invalid log level: should be one integer");
            opt.level = (logLevel) SvIV_nomg(val);
        }
        if ( (val = xlog_option(aTHX_ opts, STR_WITH_LEN("quiet"))) ) {
            if (!XLOG_IOK(val)) croak("invalid quiet value: should be one integer 0 or 1");
            opt.quiet = (logLevel) SvIV_nomg(val);
        }
        if ( (val = xlog_option(aTHX_ opts, STR_WITH_LEN("logfile"))) || (val = xlog_option(aTHX_ opts, STR_WITH_LEN("path"))) ) {
            STRLEN len;
            char *src;

            if (!XLOG_POK(val)) croak("invalid logfile path: must be a string");
            src = SvPV_nomg(val, len);
            if ( memchr(src, '\0', len) ) /* the C path would end early */
                croak("invalid logfile path: contains NUL");
            if (len >= sizeof(opt.filepath))
                croak("file path too long max=256!");
            strcpy(opt.filepath, src); /* do a copy to the object */
        }
    }

    /* every option is valid: a croak above leaks nothing */
    Newx( mylogger, 1, MyLogger );
    StructCopy( &opt, mylogger, MyLogger );

    /* the pointer lives in magic on the referent: Perl code cannot forge or copy it */
    obj = newSV(0);
    sv_magicext( obj, NULL, PERL_MAGIC_ext, &xlog_vtbl, (const char *) mylogger, 0 )->mg_flags |= MGf_LOCAL | MGf_DUP;
    RETVAL = sv_bless( newRV_noinc(obj), gv_stashsv(classname, GV_ADD) );
}
OUTPUT:
    RETVAL

void
xlog_loggers(...)
ALIAS:
        XS::Logger::info                 = 1
        XS::Logger::warn                 = 2
        XS::Logger::error                = 3
        XS::Logger::die                  = 4
        XS::Logger::panic                = 5
        XS::Logger::fatal                = 6
        XS::Logger::debug                = 7
PREINIT:
        SV *ret;
        SV* self; /* optional */
        SV* obj = NULL; /* the referent of self, held for the call */
CODE:
{
     logLevel level = LOG_DISABLE;
     bool dolog = true;
     MyLogger* mylogger = NULL; /* can be null when not called on an object */
     int args_start_at = 0;
     bool should_die = false;
     const char *msg = EMPTY_STR;
     STRLEN len = 0;
     SV *msgsv = &PL_sv_no; /* the message as an SV, for the die/fatal croak */
     const char *source = EMPTY_STR; /* $0, the application name */

     switch (ix) {
         case 1: /* info */
             level = LOG_INFO;
         break;
         case 2: /* warn */
             level = LOG_WARN;
         break;
         case 3: /* error */
            level = LOG_ERROR;
         break;
         case 4: /* die */
            level = LOG_ERROR;
            should_die = true;
         break;
         case 5: /* panic */
         case 6: /* fatal */
            level = LOG_FATAL;
            should_die = true;
         break;
         case 7:
            level = LOG_DEBUG;
         break;
         default:
            level = LOG_DISABLE;
     }

     if ( items ) /* get magic once here: the argument loop below skips ST(0) */
        SvGETMAGIC( ST(0) );

     /* a method call only when the first argument is an XS::Logger object */
     if ( items && SvROK(ST(0)) && SvOBJECT(SvRV(ST(0))) && sv_derived_from(ST(0), "XS::Logger") ) {
        self = ST(0);
        args_start_at = 1;
        mylogger = xlog_self(aTHX_ self);
        /* hold the object until the call ends: formatting can drop its last reference */
        obj = sv_2mortal( SvREFCNT_inc_simple_NN( SvRV(self) ) );
        /* check the caller level */
        if ( level < mylogger->level )
            dolog = false;
     }

     /* build the message once, when it is logged or carried by the croak below */
     if ( dolog || should_die ) {
        if ( items > ( 11 + args_start_at ) ) /* a cap of 10 arguments + 1 format + 1 for self */
            croak("Too many args to the caller (max=10).");

        if ( items > args_start_at ) {
            IV i;
            SV *copies[11]; /* the format and up to 10 arguments */
            SV *fmtsv;

            /* read each argument once (get magic included) into a private mortal copy:
               formatting then neither calls FETCH again nor sees an argument freed */
            for ( i = args_start_at ; i < items ; ++i ) {
                SV *arg = ST(i);

                if ( i ) SvGETMAGIC(arg);
                if ( !SvOK(arg) )
                    croak( "Invalid element item %i - not an SV.", (int) i );
                copies[i - args_start_at] = sv_newmortal();
                sv_setsv_flags( copies[i - args_start_at], arg, SV_NOSTEAL );
                SvREADONLY_on( copies[i - args_start_at] ); /* a %n the scan misses croaks in sv_vcatpvfn */
            }
            fmtsv = copies[0];
            if ( !SvPOKp(fmtsv) && !SvIOKp(fmtsv) && !sv_isobject(fmtsv) ) /* an object logs as its string form */
                croak("First argument must be a string.");

            if ( items == args_start_at + 1 ) { /* a single argument is the message itself */
                msgsv = fmtsv;
                msg = SvPV_const( fmtsv, len );
            } else { /* a format plus arguments: Perl's sprintf over the SVs */
                STRLEN patlen;
                const char *pat = SvPV_const( fmtsv, patlen );
                SV *out = sv_2mortal( newSVpvs("") );
                /* the pattern bytes may be lent by another SV that an argument's overload can rewrite */
                SV *patcopy = sv_2mortal( newSVpvn(pat, patlen) );

                pat = SvPVX_const( patcopy );

                if ( xlog_format_has_n( pat, patlen ) )
                    croak("Invalid log format: %%n is not supported");

                if ( DO_UTF8(fmtsv) ) SvUTF8_on(out);
                sv_vcatpvfn( out, pat, patlen, NULL, &copies[1], items - args_start_at - 1, NULL );
                for ( i = 1; i < items - args_start_at; ++i ) /* an overload cleared READONLY: a %n may have run */
                    if ( !SvREADONLY(copies[i]) )
                        croak("Invalid log format: %%n is not supported");
                msgsv = out;
                msg = SvPV_const( out, len );
            }
        }
     }

     /* $0 and $XS::Logger::PATH_FILE are read before the logger lookup and the file lock */
     if ( dolog ) {
        STRLEN slen;
        const char *s0;
        SV *tmp; /* SvPV* macros take a plain variable: before perl 5.38 they evaluate it more than once */

        /* each borrowed buffer is escaped into a mortal before the next Perl code (FETCH, overload) runs */
        tmp = xlog_escape(aTHX_ msg, len); /* caller text cannot forge log lines */
        msg = SvPV_const( tmp, len );
        tmp = sv_mortalcopy( get_sv("0", GV_ADD) );
        s0 = SvPV_const( tmp, slen );
        tmp = xlog_escape(aTHX_ s0, slen); /* $0 is caller text too */
        source = SvPV_nolen( tmp );

        xlog_fetch_path_file(aTHX);
     }

     if ( obj ) /* formatting can run DESTROY on the logger: look it up again */
        mylogger = xlog_logger(aTHX_ obj);

     if (dolog)
        do_log( mylogger, level, source, msg, len );

     if ( should_die ) /* maybe fatal needs to exit */ {
        /* exit level [panic] [pid=6904] (This is a message): an SV keeps NUL bytes and UTF-8 */
        croak_sv( sv_2mortal( newSVpvf( "exit level [%s] [pid=%d] (%" SVf ")\n",
            LOG_LEVEL_NAMES_lc[level], (int) getpid(), SVfARG(msgsv) ) ) );
     }

     /* no need to return anything there */
     XSRETURN_EMPTY;
}

SV*
xlog_getters(sv_self)
    SV* sv_self;
ALIAS:
     XS::Logger::get_pid               = 1
     XS::Logger::use_color             = 2
     XS::Logger::get_level             = 3
     XS::Logger::get_quiet             = 4
     XS::Logger::get_file_path         = 5
     XS::Logger::logfile               = 5
PREINIT:
    MyLogger* self;
    char *fp;
CODE:
{   /* some getters: mainly used for test for now to access internals */
    if ( ix == 5 )
        xlog_fetch_path_file(aTHX);
    self = xlog_self(aTHX_ sv_self);

    switch (ix) {
        case 1:
             RETVAL = newSViv( self->pid );
        break;
        case 2:
             RETVAL = newSViv( self->use_color );
        break;
        case 3:
             RETVAL = newSViv( (int) self->level );
        break;
        case 4:
             RETVAL = newSViv( (int) self->quiet );
        break;
        case 5:
        	 fp = _file_path_for_logger( self );
             RETVAL = newSVpv( fp, strlen(fp) );
        break;        
        default:
             XSRETURN_EMPTY;
     }
}
OUTPUT:
    RETVAL

void
xlog_setters(sv_self, value)
    SV* sv_self;
    SV* value;
ALIAS:
     XS::Logger::set_level             = 1
     XS::Logger::set_quiet             = 2
PREINIT:
    MyLogger* self;
    IV iv;
CODE:
{
    /* read the value (get magic included) before the logger: a FETCH can destroy it */
    SvGETMAGIC(value);
    if ( !XLOG_IOK(value) )
        croak( ix == 2 ? "invalid quiet value: must be interger." : "invalid level: must be interger." );
    iv = SvIV_nomg(value);
    self = xlog_self(aTHX_ sv_self);
    switch (ix) {
        case 1:
             self->level = iv;
        break;
        case 2:
             self->quiet = iv;
        break;
        default:
             croak("undefined setter");
     }

     XSRETURN_EMPTY;
}

void
xlog_DESTROY(self)
    SV* self;
PREINIT:
    MAGIC *mg;
CODE:
{
    /* free the logger once: a second DESTROY or a forged object is a no-op */
    mg = xlog_find_magic(aTHX_ self);
    if ( mg )
        xlog_free_logger( mg );
}

BOOT:
{
    HV *stash;
    SV *sv;
    stash = gv_stashpvn("XS::Logger", 10, TRUE);

    newCONSTSUB(stash, "_loaded", newSViv(1) );
    newCONSTSUB(stash, "DEBUG_LOG_LEVEL", newSViv( LOG_DEBUG ) );
    newCONSTSUB(stash, "INFO_LOG_LEVEL", newSViv( LOG_INFO ) );
    newCONSTSUB(stash, "WARN_LOG_LEVEL", newSViv( LOG_WARN ) );
    newCONSTSUB(stash, "ERROR_LOG_LEVEL", newSViv( LOG_ERROR ) );
    newCONSTSUB(stash, "FATAL_LOG_LEVEL", newSViv( LOG_FATAL ) );
    newCONSTSUB(stash, "DISABLE_LOG_LEVEL", newSViv( LOG_DISABLE ) );

    sv = get_sv("XS::Logger::PATH_FILE", GV_ADD|GV_ADDMULTI);
    if ( ! SvPOK(sv) ) { /* preserve any value set before loading the module */
        SvREFCNT_inc(sv);
        sv_setpv(sv, DEFAULT_LOG_FILE);
    }
}
