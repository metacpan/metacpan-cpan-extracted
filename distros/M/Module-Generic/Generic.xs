/*---------------------------------------------------------------------------
 * Module::Generic - Generic.xs
 * Version v0.3.1
 * Copyright(c) 2026 DEGUEST Pte. Ltd.
 * Author: Jacques Deguest <jack@deguest.jp>
 * Created  2026/03/07
 * Modified 2026/12/16
 *
 * XS implementations of the most frequently called type-inspection helpers.
 * + integration of a class loading check with _is_class_loaded
 * + deep cloning feature with the method _deep_clone, replacing the dependency on Clone.
 * Moving them here eliminates Perl dispatch overhead and the temporary
 * allocations created by the Perl call stack on every invocation.
 *
 * XS bindings for libmagic, loaded dynamically at runtime via dlopen(3).
 *
 * Design goals:
 *   - No magic.h required at build time
 *   - No libmagic-dev / file-devel required at build time
 *   - Only libmagic.so.1 (the binary runtime package) needed at runtime
 *   - All symbols resolved via dlopen + dlsym in the BOOT block
 *   - If dlopen fails (libmagic absent), BOOT does NOT croak — instead it
 *     sets $Module::Generic::File::Magic::BACKEND to "json" so the Perl
 *     layer falls back to the pure-Perl JSON backend
 *   - Optional symbols (magic_getflags, magic_version, magic_compile,
 *     magic_check, magic_list) silently degrade to undef if absent
 *
 * The magic_t cookie is stored and passed as a Perl IV (integer large
 * enough to hold a pointer on both ILP32 and LP64 platforms).
 *
 * NOTE on MODULE vs PACKAGE:
 * MODULE = Module::Generic so that XSLoader::load("Module::Generic") in
 * Magic.pm resolves the bootstrap symbol boot_Module__Generic correctly,
 * matching the Generic.so produced by EUMM with NAME = "Module::Generic".
 * PACKAGE = Module::Generic::File::Magic installs all XS functions in the
 * correct namespace. This pattern is also used by Time::HiRes and POSIX.
 *---------------------------------------------------------------------------*/
/*
 * Portions of the class-loading detection logic are derived from
 * Class::Load::XS by Matt S. Trout and contributors.
 *
 * Copyright (c) the Class::Load::XS authors.
 * This code is free software; you can redistribute it and/or modify it
 * under the same terms as Perl itself.
 *
 * Adapted for Module::Generic by Jacques Deguest.
 *---------------------------------------------------------------------------*/
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <dlfcn.h>
#include <stddef.h>
#include <string.h>

/*
 * Opaque handle type.
 * libmagic defines magic_t as struct magic_set* internally; we treat it
 * as void* since we never dereference it.
 */
typedef void* magic_t;

/*
 * Function pointer typedefs: mirrors <magic.h> without including it.
 */
typedef magic_t     (*fn_magic_open)        ( int flags );
typedef void        (*fn_magic_close)       ( magic_t cookie );
typedef int         (*fn_magic_load)        ( magic_t cookie, const char* filename );
typedef const char* (*fn_magic_file)        ( magic_t cookie, const char* filename );
typedef const char* (*fn_magic_buffer)      ( magic_t cookie, const void* buffer, size_t length );
typedef const char* (*fn_magic_descriptor)  ( magic_t cookie, int fd );
typedef const char* (*fn_magic_error)       ( magic_t cookie );
typedef int         (*fn_magic_setflags)    ( magic_t cookie, int flags );
typedef int         (*fn_magic_getflags)    ( magic_t cookie );          /* optional */
typedef int         (*fn_magic_version)     ( void );                    /* optional */
typedef int         (*fn_magic_compile)     ( magic_t cookie, const char* filename ); /* optional */
typedef int         (*fn_magic_check)       ( magic_t cookie, const char* filename ); /* optional */
typedef int         (*fn_magic_list)        ( magic_t cookie, const char* filename ); /* optional */

/*
 * Module-level state.
 * Populated once in BOOT; never freed (library lives for the process).
 */
static void*                _libhandle   = NULL;

/* Required; set only when dlopen succeeds */
static fn_magic_open        _fn_open        = NULL;
static fn_magic_close       _fn_close       = NULL;
static fn_magic_load        _fn_load        = NULL;
static fn_magic_file        _fn_file        = NULL;
static fn_magic_buffer      _fn_buffer      = NULL;
static fn_magic_descriptor  _fn_descriptor  = NULL;
static fn_magic_error       _fn_error       = NULL;
static fn_magic_setflags    _fn_setflags    = NULL;

/* Optional; NULL when absent; callers check before use */
static fn_magic_getflags    _fn_getflags    = NULL;
static fn_magic_version     _fn_version     = NULL;
static fn_magic_compile     _fn_compile     = NULL;
static fn_magic_check       _fn_check       = NULL;
static fn_magic_list        _fn_list        = NULL;

/*
 * _resolve( handle, name )
 * Calls dlsym; returns the symbol or NULL on failure.
 * Used for required symbols; the BOOT block checks the return value.
 */
static void*
_resolve( void* handle, const char* name )
{
    return( dlsym( handle, name ) );
}

/*
 * _set_backend( pkg, value )
 * Sets $Module::Generic::File::Magic::BACKEND to the given string value.
 */
static void
_set_backend( pTHX_ const char* value )
{
    /* Use GV_ADD | GV_ADDMULTI to mark the symbol as "seen multiple times",
     * suppressing the "used only once" warning from DynaLoader. */
    SV* sv = get_sv( "Module::Generic::File::Magic::BACKEND", GV_ADD | GV_ADDMULTI );
    sv_setpv( sv, value );
    SvPOK_on( sv );
}

/* mg_get_sv_arg: safely fetch argument n from the XS stack.
 * Returns &PL_sv_undef when n is beyond the actual argument count, preventing the
 * "uninitialized value in subroutine entry" warning that xsubpp-declared SV* parameters
 * generate when undef is passed. */
static SV*
mg_get_sv_arg( I32 n, I32 count, SV** sp )
{
    SV* sv;
    if( n >= count )
        return( &PL_sv_undef );
    sv = sp[n];
    /* For tied scalars, SvGETMAGIC alone does not update SvROK.
     * We need a full copy via sv_mortalcopy which triggers FETCH and returns a new SV
     * reflecting the actual underlying value.
     * This mirrors what Scalar::Util::reftype() does internally. */
    if( SvGMAGICAL( sv ) )
        sv = sv_mortalcopy( sv );
    return( sv );
}

/*
 * mg_is_valid_class_name( $class )
 *
 * Validates that the supplied class name is syntactically valid without autovivifying
 * any stash.
 *
 * Accepted format:
 *
 *     Foo
 *     Foo::Bar
 *     Foo::Bar::Baz
 *
 * Rejected:
 *
 *     ""
 *     ::Foo
 *     Foo:
 *     Foo:::Bar
 *     Foo-Bar
 *     Foo Bar
 *
 * On success, returns TRUE and provides direct access to the underlying
 * class name string and length.
 *
 * This performs only syntactic validation; it does not check whether the
 * package actually exists.
 */
static bool
mg_is_valid_class_name( pTHX_ SV* klass, const char** namep, STRLEN* lenp )
{
    const char* s;
    STRLEN len;
    STRLEN i;
    int need_ident = 1;

    if( !klass )
    {
        return( FALSE );
    }

    SvGETMAGIC( klass );

    if( !SvOK( klass ) || SvROK( klass ) )
    {
        return( FALSE );
    }

    s = SvPV( klass, len );

    if( len == 0 )
    {
        return( FALSE );
    }

    for( i = 0; i < len; i++ )
    {
        unsigned char c = (unsigned char)s[i];

        if( need_ident )
        {
            if( !( ( c >= 'A' && c <= 'Z' ) ||
                   ( c >= 'a' && c <= 'z' ) ||
                   c == '_' ) )
            {
                return( FALSE );
            }

            need_ident = 0;
        }
        else if( c == ':' )
        {
            if( i + 1 >= len || s[i + 1] != ':' )
            {
                return( FALSE );
            }

            i++;
            need_ident = 1;
        }
        else if( !( ( c >= 'A' && c <= 'Z' ) ||
                    ( c >= 'a' && c <= 'z' ) ||
                    ( c >= '0' && c <= '9' ) ||
                    c == '_' ) )
        {
            return( FALSE );
        }
    }

    if( need_ident )
    {
        return( FALSE );
    }

    *namep = s;
    *lenp  = len;

    return( TRUE );
}

/*
 * mg_inc_has_class( $class )
 *
 * Checks whether a class appears in %INC.
 *
 * The class name is converted to its corresponding .pm path:
 *
 *     Foo::Bar -> Foo/Bar.pm
 *
 * and looked up directly in Perl's global %INC hash.
 *
 * This is the most reliable indication that a module file has been loaded through
 * require/use.
 *
 * Returns TRUE if the module path exists in %INC, FALSE otherwise.
 */
static bool
mg_inc_has_class( pTHX_ const char* name, STRLEN len )
{
    HV* inc;
    char* pm;
    STRLEN i;
    STRLEN j = 0;
    bool found;

    inc = GvHV( PL_incgv );

    if( !inc )
    {
        return( FALSE );
    }

    Newx( pm, len + 4, char );

    for( i = 0; i < len; i++ )
    {
        if( name[i] == ':' && i + 1 < len && name[i + 1] == ':' )
        {
            pm[j++] = '/';
            i++;
        }
        else
        {
            pm[j++] = name[i];
        }
    }

    pm[j++] = '.';
    pm[j++] = 'p';
    pm[j++] = 'm';
    pm[j]   = '\0';

    found = hv_exists( inc, pm, (I32)j ) ? TRUE : FALSE;

    Safefree( pm );

    return( found );
}

/*
 * mg_stash_has_sub( $stash )
 *
 * Iterates through a package stash and looks for at least one CODE entry.
 *
 * This mirrors part of the detection strategy used by Class::Load::XS.
 *
 * IMPORTANT:
 *
 * The presence of a CODE entry does not necessarily mean that a module file has been
 * loaded. Perl may create stubs, forward declarations, or partially populated package
 * symbols during compilation.
 *
 * Consequently, this helper should be considered heuristic only and must not be treated
 * as equivalent to a positive %INC lookup.
 *
 * Returns TRUE if at least one CV is found in the stash.
 */
static bool
mg_stash_has_sub( pTHX_ HV* stash )
{
    HE* he;

    hv_iterinit( stash );

    while( ( he = hv_iternext( stash ) ) )
    {
        GV* gv = (GV*)HeVAL( he );
        STRLEN keylen;
        const char* key = HePV( he, keylen );
        SV* cv = NULL;

        if( isGV( gv ) )
        {
            cv = (SV*)GvCVu( gv );
        }
        else
        {
            gv_init( gv, stash, key, keylen, GV_ADDMULTI );
            cv = (SV*)GvCV( gv );
        }

        if( cv )
        {
            return( TRUE );
        }
    }

    return( FALSE );
}

/*
 * mg_stash_has_loaded_markers( $stash )
 *
 * Checks whether a package stash contains strong indicators that the package has
 * been initialised.
 *
 * Current markers:
 *
 *     $VERSION
 *     @ISA
 *
 * These are commonly populated by fully loaded Perl modules and provide a safer
 * fallback than simply detecting the existence of a package stash.
 *
 * Unlike %INC, this remains heuristic because a package may manually populate these
 * symbols without having been loaded from a .pm file.
 *
 * Returns TRUE if any recognised marker is found.
 */
/*
 * NOTE:
 *
 * We intentionally do NOT treat the mere presence of CODE symbols as proof that a
 * module has been loaded. Perl may create stubs and package entries during
 * compilation long before a corresponding require() succeeds.
 *
 * This avoids false positives such as:
 *
 *     MIME::Base64::encode_base64(...)
 *
 * where the symbol may exist but MIME::Base64 has not yet been loaded.
 */
static bool
mg_stash_has_loaded_markers( pTHX_ HV* stash )
{
    SV** svp;
    GV* gv;
    SV* sv;
    AV* av;

    svp = hv_fetchs( stash, "VERSION", 0 );

    if( svp && *svp && isGV( *svp ) )
    {
        gv = (GV*)*svp;
        sv = GvSV( gv );

        if( sv )
        {
            if( SvROK( sv ) )
            {
                if( sv_isobject( sv ) || SvOK( SvRV( sv ) ) )
                {
                    return( TRUE );
                }
            }
            else if( SvOK( sv ) )
            {
                return( TRUE );
            }
        }
    }

    svp = hv_fetchs( stash, "ISA", 0 );

    if( svp && *svp && isGV( *svp ) )
    {
        gv = (GV*)*svp;
        av = GvAV( gv );

        if( av && av_len( av ) != -1 )
        {
            return( TRUE );
        }
    }

    return( FALSE );
}

/*---------------------------------------------------------------------------
 * Deep cloning engine (replaces the dependency on Clone)
 *
 * Portions of this deep cloning engine are derived from Clone 0.51
 * by Ray Finch, with contributions from Breno G. de Oliveira,
 * Nicolas Rochelemagne, Florian Ragwitz and other contributors.
 *
 * Copyright 2001-2026 Ray Finch. All Rights Reserved.
 * Distributed under the same terms as Perl itself.
 *
 * Adapted for Module::Generic by Jacques Deguest.
 *
 * Differences with Clone 0.51, all of them deliberate:
 *
 *   1. PERL_MAGIC_ext ('~') is never copied, and svt_dup is never called.
 *      svt_dup is part of the ithreads cloning protocol: it may only be
 *      called from perl_clone(), with a valid CLONE_PARAMS and an active
 *      PL_ptr_table. Clone called it with a NULL CLONE_PARAMS, which crashes
 *      any callback using sv_dup()/sv_dup_inc() on a threaded perl. On a
 *      non-threaded perl, such callbacks are usually compiled as no-ops, so
 *      Clone ended up with two SVs sharing the same mg_ptr, each of them
 *      freeing it through svt_free: use-after-free, then double free.
 *
 *   2. A blessed referent carrying opaque XS state (ext magic with a mg_ptr,
 *      or with a free or dup callback) is not deep-copied by this engine.
 *      Instead, its class is asked to clone it by calling its clone() method.
 *      If the class has no clone() method, we croak with an explicit error
 *      rather than returning a corrupted or aliased object.
 *      Unblessed SVs with such magic are copied without that magic, as
 *      Clone did, which is memory safe.
 *
 *   3. The hand-rolled copy-on-write sharing of string buffers is removed.
 *      newSVsv() already performs copy-on-write on perls that support it,
 *      and manipulating CowREFCNT directly relies on internals that are not
 *      part of the public API.
 *---------------------------------------------------------------------------*/

#define MG_CLONE_KEY( x ) ( (char*)&( x ) )

/* Maximum recursion depth before switching to the iterative cloner.
 * See Clone 0.51 for the rationale behind these values (GH #77). */
#if defined( _WIN32 ) || defined( __CYGWIN__ )
#define MG_CLONE_MAX_DEPTH 2000
#else
#define MG_CLONE_MAX_DEPTH 4000
#endif

/* Key in PL_modglobal under which we keep the set of referents whose clone()
 * method is currently being called, to detect recursive delegation. */
#define MG_CLONE_DELEGATING_KEY "Module::Generic::_deep_clone::delegating"

typedef struct
{
    /* Source SV address => its clone. Registering a clone before recursing
     * into it is what makes circular references safe. */
    HV* seen;
    /* Clones of weak references, weakened only once the whole graph is
     * built, so no referent is freed half way (Clone GH #15). */
    AV* weakrefs;
    AV* links;
    int complete;
} mg_clone_ctx;

/* A source container paired with its already allocated, still empty clone. */
typedef struct
{
    SV* src;
    SV* dst;
    int depth;
    int native_only;
} mg_clone_task;

typedef struct
{
    mg_clone_task* items;
    I32 len;
    I32 max;
    /* Scratch buffer used by mg_clone_rv_chain to walk reference chains.
     * mg_clone_rv_chain never re-enters itself, so one buffer is enough. */
    SV** chain;
    I32 chain_max;
} mg_clone_queue;

static SV* mg_clone_sv( pTHX_ SV* ref, mg_clone_ctx* ctx, int depth, int rdepth );
static int mg_clone_magic( pTHX_ SV* ref, SV* clone, mg_clone_ctx* ctx, int rdepth, mg_clone_queue* q );
static SV* mg_clone_elem( pTHX_ SV* e, mg_clone_ctx* ctx, int depth, int rdepth, mg_clone_queue* q );
static void mg_clone_queue_push( pTHX_ mg_clone_queue* q, SV* src, SV* dst, int depth, int native_only );
static void mg_clone_hv( pTHX_ HV* self, HV* clone, mg_clone_ctx* ctx, int depth, int rdepth );

static SV**
mg_clone_fetch( pTHX_ mg_clone_ctx* ctx, SV* src )
{
    return( hv_fetch( ctx->seen, MG_CLONE_KEY( src ), PTRSIZE, 0 ) );
}

/* Registers clone as the clone of src. The seen hash takes its own reference. */
static void
mg_clone_store( pTHX_ mg_clone_ctx* ctx, SV* src, SV* clone )
{
    if( !hv_store( ctx->seen, MG_CLONE_KEY( src ), PTRSIZE, SvREFCNT_inc( clone ), 0 ) )
    {
        SvREFCNT_dec( clone );
        croak( "Module::Generic: unable to store clone in the seen hash" );
    }
}

/* Is obj a threads::shared::tie instance? (Clone GH #18) */
static int
mg_clone_is_shared_tie( pTHX_ SV* obj )
{
    HV* stash;
    const char* name;
    if( !obj || !SvROK( obj ) || !SvOBJECT( SvRV( obj ) ) )
        return( 0 );
    stash = SvSTASH( SvRV( obj ) );
    name = stash ? HvNAME( stash ) : NULL;
    return( name != NULL && strEQ( name, "threads::shared::tie" ) );
}

/* Is this ext magic entry holding state we cannot safely duplicate?
 * A mg_ptr owned by an XS module, or a free or dup callback, means the
 * magic manages a resource whose ownership cannot be shared. */
static int
mg_clone_is_opaque_magic( MAGIC* mg )
{
    if( mg->mg_type != PERL_MAGIC_ext )
        return( 0 );
    if( mg->mg_ptr != NULL )
        return( 1 );
    if( mg->mg_virtual && ( mg->mg_virtual->svt_free || mg->mg_virtual->svt_dup ) )
        return( 1 );
    return( 0 );
}

/* Does sv carry at least one opaque ext magic entry? */
static int
mg_clone_has_opaque_magic( SV* sv )
{
    MAGIC* mg;
    if( SvTYPE( sv ) < SVt_PVMG )
        return( 0 );
    for( mg = SvMAGIC( sv ); mg; mg = mg->mg_moremagic )
    {
        if( mg_clone_is_opaque_magic( mg ) )
            return( 1 );
    }
    return( 0 );
}

/* DBI handles are live resources, not ordinary tied hashes. An outer
 * handle is tied to the native inner handle. Share the resource rather
 * than cloning the tie object or opening another database connection. */
static int
mg_clone_is_dbi_handle( pTHX_ SV* rv )
{
    SV* referent;
    MAGIC* mg;
    if( !rv || !SvROK( rv ) )
        return( 0 );
    referent = SvRV( rv );
    if( SvTYPE( referent ) != SVt_PVHV || !SvOBJECT( referent ) || !SvMAGICAL( referent ) )
        return( 0 );
    if( mg_clone_has_opaque_magic( referent ) )
        return( sv_derived_from( rv, "DBI::common" ) );
    mg = mg_find( referent, PERL_MAGIC_tied );
    return( mg && mg->mg_obj && SvROK( mg->mg_obj ) &&
        SvTYPE( SvRV( mg->mg_obj ) ) == SVt_PVHV && SvOBJECT( SvRV( mg->mg_obj ) ) &&
        mg_clone_has_opaque_magic( SvRV( mg->mg_obj ) ) &&
        sv_derived_from( rv, "DBI::common" ) && sv_derived_from( mg->mg_obj, "DBI::common" ) );
}

/* Copy the reference slot, not the handle, preserving weak references. */
static SV*
mg_clone_share_dbi( pTHX_ SV* rv, mg_clone_ctx* ctx )
{
    SV** seen = mg_clone_fetch( aTHX_ ctx, rv );
    SV* copy;
    if( seen )
        return( SvREFCNT_inc( *seen ) );
    copy = newRV_inc( SvRV( rv ) );
    SAVEFREESV( copy );
    mg_clone_store( aTHX_ ctx, rv, copy );
    if( SvWEAKREF( rv ) )
        av_push( ctx->weakrefs, SvREFCNT_inc_simple_NN( copy ) );
    return( SvREFCNT_inc( copy ) );
}

/* Must this referent be cloned by its own class rather than by us? */
static int
mg_clone_needs_delegation( SV* referent )
{
    return( referent && SvOBJECT( referent ) && mg_clone_has_opaque_magic( referent ) );
}

/* Croaks if the object returned by a delegated clone() still shares the
 * opaque state of the source, which would bring back the double free. */
static void
mg_clone_check_not_shared( pTHX_ SV* src, SV* dst, const char* klass )
{
    MAGIC* smg;
    MAGIC* dmg;
    for( smg = SvMAGIC( src ); smg; smg = smg->mg_moremagic )
    {
        int found = 0;
        if( !mg_clone_is_opaque_magic( smg ) )
            continue;
        if( SvTYPE( dst ) >= SVt_PVMG )
        {
            for( dmg = SvMAGIC( dst ); dmg; dmg = dmg->mg_moremagic )
            {
                if( dmg->mg_type != PERL_MAGIC_ext )
                    continue;
                if( smg->mg_ptr && dmg->mg_ptr == smg->mg_ptr )
                    croak( "Module::Generic: %s::clone() returned an object sharing the XS state of the original; refusing to use it", klass );
                if( mg_clone_is_opaque_magic( dmg ) && dmg->mg_virtual == smg->mg_virtual && ( !smg->mg_ptr || dmg->mg_ptr ) )
                    found = 1;
            }
        }
        if( !found )
            croak( "Module::Generic: %s::clone() did not preserve the expected XS state", klass );
    }
}

/* Clones the object referenced by rv by calling its class clone() method.
 * An opt-in native-only hook lets the engine copy Perl hash attributes.
 * The referent of rv must satisfy mg_clone_needs_delegation().
 * Returns a new RV owned by the caller. */
static SV*
mg_clone_delegate( pTHX_ SV* rv, mg_clone_ctx* ctx, int depth, int rdepth, mg_clone_queue* q )
{
    SV* referent = SvRV( rv );
    HV* stash = SvSTASH( referent );
    const char* klass = HvNAME( stash ) ? HvNAME( stash ) : "__ANON__";
    SV** seen;
    SV** svp;
    HV* delegating;
    SV* key;
    SV* result;
    SV* new_referent;
    I32 count;
    const char* method = "clone";
    int native_only = 0;

    /* Same object reached through another path: reuse its clone. */
    if( ( seen = mg_clone_fetch( aTHX_ ctx, referent ) ) )
        return( newRV_inc( *seen ) );

    /* An opt-in hook copies only the native state. We can then clone the
     * Perl hash attributes using the same graph context, including aliases
     * and cycles that cross the boundary of the XS object. */
    if( SvTYPE( referent ) == SVt_PVHV && gv_fetchmethod_autoload( stash, "_deep_clone_native", FALSE ) )
    {
        native_only = 1;
        method = "_deep_clone_native";
    }
    if( !native_only && !gv_fetchmethod_autoload( stash, "clone", TRUE ) )
        croak( "Module::Generic: cannot clone an object of class %s: it holds opaque XS state, and its class provides no clone() method", klass );

    svp = hv_fetch( PL_modglobal, MG_CLONE_DELEGATING_KEY, (I32)( sizeof( MG_CLONE_DELEGATING_KEY ) - 1 ), 1 );
    if( !svp )
        croak( "Module::Generic: unable to access PL_modglobal" );
    if( !SvROK( *svp ) || SvTYPE( SvRV( *svp ) ) != SVt_PVHV )
        sv_setsv( *svp, sv_2mortal( newRV_noinc( (SV*)newHV() ) ) );
    delegating = (HV*)SvRV( *svp );

    key = sv_2mortal( newSVpvn( MG_CLONE_KEY( referent ), PTRSIZE ) );
    if( hv_exists_ent( delegating, key, 0 ) )
        croak( "Module::Generic: recursive clone() delegation detected for an object of class %s; its clone() method must not deep-clone the object itself through Module::Generic", klass );

    {
        dSP;
        ENTER;
        SAVETMPS;
        hv_store_ent( delegating, key, newSViv( 1 ), 0 );
        /* Removed when leaving this scope, including on croak. */
        SAVEHDELETE( delegating, key );

        PUSHMARK( SP );
        XPUSHs( rv );
        PUTBACK;
        count = call_method( method, G_SCALAR );
        SPAGAIN;
        result = ( count == 1 ) ? POPs : &PL_sv_undef;
        PUTBACK;

        if( !SvROK( result ) || !SvOBJECT( SvRV( result ) ) )
            croak( "Module::Generic: %s::clone() did not return an object", klass );
        new_referent = SvRV( result );
        if( new_referent == referent )
            croak( "Module::Generic: %s::clone() returned the original object instead of a copy", klass );
        if( SvSTASH( new_referent ) != stash )
            croak( "Module::Generic: %s::clone() returned an object of a different class", klass );
        mg_clone_check_not_shared( aTHX_ referent, new_referent, klass );
        if( native_only && ( SvTYPE( new_referent ) != SVt_PVHV || HvKEYS( (HV*)new_referent ) != 0 ) )
            croak( "Module::Generic: %s::_deep_clone_native() must return an empty hash object holding independent XS state", klass );

        /* Keep the referent alive past FREETMPS: this reference is handed to
         * the RV we return below. */
        SvREFCNT_inc_simple_void_NN( new_referent );
        FREETMPS;
        LEAVE;
    }

    SAVEFREESV( new_referent );
    mg_clone_store( aTHX_ ctx, referent, new_referent );
    if( native_only )
    {
        if( q )
            mg_clone_queue_push( aTHX_ q, referent, new_referent, depth, 1 );
        else
            mg_clone_hv( aTHX_ (HV*)referent, (HV*)new_referent, ctx, depth, rdepth );
    }
    return( newRV_inc( new_referent ) );
}

/* ------------------------------------------------------------------------
 * Iterative cloning, used once rdepth exceeds MG_CLONE_MAX_DEPTH, so that
 * the C stack usage does not depend on the nesting depth (Clone GH #121,
 * GH #146).
 * ------------------------------------------------------------------------ */

/* Registered with SAVEDESTRUCTOR_X so the queue is released on the normal
 * path as well as when cloning croaks. */
static void
mg_clone_queue_free( pTHX_ void* p )
{
    mg_clone_queue* q = (mg_clone_queue*)p;
    I32 i;
    for( i = 0; i < q->len; i++ )
        SvREFCNT_dec( q->items[i].src );
    Safefree( q->items );
    Safefree( q->chain );
    Safefree( q );
}

static void
mg_clone_queue_push( pTHX_ mg_clone_queue* q, SV* src, SV* dst, int depth, int native_only )
{
    if( q->len >= q->max )
    {
        q->max = q->max ? q->max * 2 : 64;
        if( q->items )
            Renew( q->items, q->max, mg_clone_task );
        else
            Newx( q->items, q->max, mg_clone_task );
    }
    /* Hold a reference to the source until the task is drained: a tied
     * FETCH, a DESTROY or a __WARN__ handler running in between could
     * otherwise free it. dst is kept alive by the seen hash. */
    q->items[q->len].src = SvREFCNT_inc_simple_NN( src );
    q->items[q->len].dst = dst;
    q->items[q->len].depth = depth;
    q->items[q->len].native_only = native_only;
    q->len++;
}

/* Returns the clone of a container, creating an empty shell and queueing it
 * the first time it is seen. The returned SV carries one reference. */
static SV*
mg_clone_shell( pTHX_ SV* ref, mg_clone_ctx* ctx, int depth, mg_clone_queue* q )
{
    SV** seen;
    SV* clone;
    if( ( seen = mg_clone_fetch( aTHX_ ctx, ref ) ) )
        return( SvREFCNT_inc( *seen ) );
    clone = ( SvTYPE( ref ) == SVt_PVHV ) ? (SV*)newHV() : (SV*)newAV();
    SAVEFREESV( clone );
    mg_clone_store( aTHX_ ctx, ref, clone );
    mg_clone_queue_push( aTHX_ q, ref, clone, depth, 0 );
    return( SvREFCNT_inc( clone ) );
}

static SV* mg_clone_rv_chain( pTHX_ SV* ref, mg_clone_ctx* ctx, int depth, int rdepth, mg_clone_queue* q );

/* Clones one element of a container without recursing into nested
 * containers: those become queued tasks instead. */
static SV*
mg_clone_elem( pTHX_ SV* e, mg_clone_ctx* ctx, int depth, int rdepth, mg_clone_queue* q )
{
    if( !e )
        return( NULL );
    if( depth == 0 )
        return( SvREFCNT_inc( e ) );

    if( SvTYPE( e ) == SVt_PVHV || SvTYPE( e ) == SVt_PVAV )
        return( mg_clone_shell( aTHX_ e, ctx, depth, q ) );

    if( SvROK( e ) )
    {
        SV* referent = SvRV( e );
        SV* new_rv;

        if( mg_clone_is_dbi_handle( aTHX_ e ) )
            return( mg_clone_share_dbi( aTHX_ e, ctx ) );

        if( mg_clone_needs_delegation( referent ) )
        {
            new_rv = mg_clone_delegate( aTHX_ e, ctx, depth, rdepth, q );
            if( SvWEAKREF( e ) )
                av_push( ctx->weakrefs, SvREFCNT_inc_simple_NN( new_rv ) );
            return( new_rv );
        }

        if( referent && ( SvTYPE( referent ) == SVt_PVAV || SvTYPE( referent ) == SVt_PVHV ) )
        {
            new_rv = newRV_noinc( mg_clone_shell( aTHX_ referent, ctx, depth, q ) );
            av_push( ctx->links, SvREFCNT_inc_simple_NN( new_rv ) );
            if( SvOBJECT( referent ) )
                sv_bless( new_rv, SvSTASH( referent ) );
            if( SvWEAKREF( e ) )
                av_push( ctx->weakrefs, SvREFCNT_inc_simple_NN( new_rv ) );
            return( new_rv );
        }
        return( mg_clone_rv_chain( aTHX_ e, ctx, depth, rdepth, q ) );
    }

    /* Plain scalar leaf: rdepth is above the limit, so mg_clone_sv takes
     * its non-recursive branch. */
    return( mg_clone_sv( aTHX_ e, ctx, 1, rdepth ) );
}

static void
mg_clone_fill_av( pTHX_ AV* src, AV* dst, mg_clone_ctx* ctx, int depth, int rdepth, mg_clone_queue* q )
{
    SV** svp;
    SV** slot;
    I32 arrlen = av_len( src );
    I32 i;
    if( arrlen < 0 )
        return;
    av_extend( dst, arrlen );
    /* Fetch from the source, which may be magical, but write straight into
     * the target, which we just created and has no magic. */
    slot = AvARRAY( dst );
    AvFILLp( dst ) = arrlen;
    for( i = 0; i <= arrlen; i++ )
    {
        svp = av_fetch( src, i, 0 );
        if( svp )
            slot[i] = mg_clone_elem( aTHX_ *svp, ctx, depth > 0 ? depth - 1 : -1, rdepth, q );
    }
}

static void
mg_clone_fill_hv( pTHX_ HV* src, HV* dst, mg_clone_ctx* ctx, int depth, int rdepth, mg_clone_queue* q )
{
    HE* next;
    if( HvKEYS( src ) > 0 )
        hv_ksplit( dst, HvKEYS( src ) );
    hv_iterinit( src );
    while( ( next = hv_iternext( src ) ) )
    {
        I32 klen;
        char* kpv = hv_iterkey( next, &klen );
        SV* val = mg_clone_elem( aTHX_ hv_iterval( src, next ), ctx, depth > 0 ? depth - 1 : -1, rdepth, q );
        if( HeKUTF8( next ) )
            klen = -klen;
        hv_store( dst, kpv, klen, val, HeHASH( next ) );
    }
}

/* Fills every queued shell. Tasks appended while draining are picked up by
 * the same loop. q->items may be reallocated by mg_clone_queue_push, hence
 * the indexing on each iteration rather than a cached pointer. */
static void
mg_clone_drain( pTHX_ mg_clone_queue* q, mg_clone_ctx* ctx, int rdepth )
{
    I32 i;
    for( i = 0; i < q->len; i++ )
    {
        SV* src = q->items[i].src;
        SV* dst = q->items[i].dst;
        if( !q->items[i].native_only && SvMAGICAL( src ) && mg_clone_magic( aTHX_ src, dst, ctx, rdepth, q ) )
            continue;
        if( SvTYPE( src ) == SVt_PVHV )
            mg_clone_fill_hv( aTHX_ (HV*)src, (HV*)dst, ctx, q->items[i].depth, rdepth, q );
        else
            mg_clone_fill_av( aTHX_ (AV*)src, (AV*)dst, ctx, q->items[i].depth, rdepth, q );
    }
}

static SV*
mg_clone_container_iterative( pTHX_ SV* ref, mg_clone_ctx* ctx, int depth, int rdepth )
{
    mg_clone_queue* q;
    SV* root;
    if( !ref )
        return( NULL );
    Newxz( q, 1, mg_clone_queue );
    ENTER;
    SAVEDESTRUCTOR_X( mg_clone_queue_free, q );
    root = mg_clone_shell( aTHX_ ref, ctx, depth, q );
    SAVEFREESV( root );
    mg_clone_drain( aTHX_ q, ctx, rdepth );
    SvREFCNT_inc_simple_void_NN( root );
    LEAVE;
    return( root );
}

/* Clones a chain of references (RV -> RV -> ... -> leaf) without recursion,
 * then rebuilds it from the bottom up (Clone GH #107).
 * A container at the end of the chain is handed to the work queue, and an
 * object holding opaque XS state is delegated to its class. */
static SV*
mg_clone_rv_chain( pTHX_ SV* ref, mg_clone_ctx* ctx, int depth, int rdepth, mg_clone_queue* q )
{
    SV** chain;
    I32 chain_len = 0;
    SV* current;
    SV* leaf_clone = NULL;
    SV* result;
    SV** seen;
    I32 i;

    if( !ref || !SvROK( ref ) )
        return( NULL );

    if( !q->chain )
    {
        q->chain_max = 64;
        Newx( q->chain, q->chain_max, SV* );
    }
    chain = q->chain;

    /* Each link is registered with a placeholder RV before descending, so a
     * chain folding back on itself is detected by mg_clone_fetch and closed
     * onto the placeholder during the rebuild. */
    current = ref;
    while( current && SvROK( current ) )
    {
        SV** already;
        SV* placeholder;

        if( ( already = mg_clone_fetch( aTHX_ ctx, current ) ) )
        {
            leaf_clone = SvREFCNT_inc( *already );
            break;
        }

        if( mg_clone_is_dbi_handle( aTHX_ current ) )
        {
            leaf_clone = mg_clone_share_dbi( aTHX_ current, ctx );
            break;
        }

        /* An object holding opaque XS state ends the chain: its clone is an
         * RV produced by its own class. */
        if( mg_clone_needs_delegation( SvRV( current ) ) )
        {
            leaf_clone = mg_clone_delegate( aTHX_ current, ctx, depth, rdepth, q );
            mg_clone_store( aTHX_ ctx, current, leaf_clone );
            if( SvWEAKREF( current ) )
                av_push( ctx->weakrefs, SvREFCNT_inc_simple_NN( leaf_clone ) );
            break;
        }

        if( chain_len >= q->chain_max )
        {
            q->chain_max *= 2;
            Renew( q->chain, q->chain_max, SV* );
            chain = q->chain;
        }
        chain[chain_len++] = current;

        /* The seen hash holds the only reference to the placeholder, so
         * nothing leaks if we croak before the rebuild. */
        placeholder = newRV_noinc( newSV( 0 ) );
        av_push( ctx->links, SvREFCNT_inc_simple_NN( placeholder ) );
        mg_clone_store( aTHX_ ctx, current, placeholder );
        SvREFCNT_dec( placeholder );

        current = SvRV( current );
    }

    if( !leaf_clone && current )
    {
        if( SvTYPE( current ) == SVt_PVAV || SvTYPE( current ) == SVt_PVHV )
        {
            leaf_clone = mg_clone_shell( aTHX_ current, ctx, depth, q );
        }
        else if( ( seen = mg_clone_fetch( aTHX_ ctx, current ) ) )
        {
            leaf_clone = SvREFCNT_inc( *seen );
        }
        else
        {
            switch( SvTYPE( current ) )
            {
#if PERL_VERSION >= 11
                case SVt_REGEXP:
#endif
                case SVt_PVLV:
                case SVt_PVCV:
                case SVt_PVGV:
                case SVt_PVFM:
                case SVt_PVIO:
                    /* Not copyable: newSVsv() would croak or stringify. */
                    leaf_clone = SvREFCNT_inc( current );
                    break;
                default:
                    leaf_clone = newSVsv( current );
                    if( SvREFCNT( current ) > 1 || SvMAGICAL( current ) )
                        mg_clone_store( aTHX_ ctx, current, leaf_clone );
                    break;
            }
        }
    }

    /* A reference without any referent: give the chain an undef leaf. */
    if( !leaf_clone )
        leaf_clone = newSV( 0 );

    /* Rebuild from the bottom up by retargeting each placeholder. */
    result = leaf_clone;
    for( i = chain_len - 1; i >= 0; i-- )
    {
        SV* rv = chain[i];
        SV** php = mg_clone_fetch( aTHX_ ctx, rv );
        SV* new_rv;
        if( !php )
            continue;
        new_rv = *php;
        SvREFCNT_dec( SvRV( new_rv ) );
        SvRV_set( new_rv, result );
        if( SvOBJECT( SvRV( rv ) ) )
            sv_bless( new_rv, SvSTASH( SvRV( rv ) ) );
        if( SvWEAKREF( rv ) )
            av_push( ctx->weakrefs, SvREFCNT_inc_simple_NN( new_rv ) );
        result = SvREFCNT_inc_simple_NN( new_rv );
    }
    return( result );
}

static SV*
mg_clone_rv_iterative( pTHX_ SV* ref, mg_clone_ctx* ctx, int depth, int rdepth )
{
    mg_clone_queue* q;
    SV* result;
    Newxz( q, 1, mg_clone_queue );
    ENTER;
    SAVEDESTRUCTOR_X( mg_clone_queue_free, q );
    result = mg_clone_rv_chain( aTHX_ ref, ctx, depth, rdepth, q );
    SAVEFREESV( result );
    mg_clone_drain( aTHX_ q, ctx, rdepth );
    SvREFCNT_inc_simple_void_NN( result );
    LEAVE;
    return( result );
}

/* ------------------------------------------------------------------------
 * Recursive cloning
 * ------------------------------------------------------------------------ */

/* Clones all magic entries of ref onto clone, except ext magic.
 * Returns the number of tie magic entries cloned; the caller then skips the
 * element iteration, since a tied container is managed by its tie object. */
static int
mg_clone_magic( pTHX_ SV* ref, SV* clone, mg_clone_ctx* ctx, int rdepth, mg_clone_queue* q )
{
    MAGIC* mg;
    int has_qr = 0;
    int magic_ref = 0;

    for( mg = SvMAGIC( ref ); mg; mg = mg->mg_moremagic )
    {
        SV* obj = NULL;
        int obj_cloned = 0;

        /* Never copy ext magic, and never call its svt_dup outside of
         * perl_clone(): see the header of this section. Objects whose ext
         * magic holds state were delegated before reaching this point. */
        if( mg->mg_type == PERL_MAGIC_ext )
            continue;

        /* threads::shared magic produces invalid tie objects once copied:
         * strip it, so the data is read through the tie instead. */
        if( mg->mg_type == PERL_MAGIC_shared_scalar || mg->mg_type == PERL_MAGIC_shared )
            continue;

        if( mg->mg_obj != NULL )
        {
            switch( mg->mg_type )
            {
                case PERL_MAGIC_qr:
                    obj = mg->mg_obj;
                    has_qr = 1;
                    break;
                case PERL_MAGIC_taint:
                case PERL_MAGIC_backref:
                case PERL_MAGIC_arylen_p:
                    continue;
                case PERL_MAGIC_tied:
                case PERL_MAGIC_tiedelem:
                case PERL_MAGIC_tiedscalar:
                    if( mg_clone_is_shared_tie( aTHX_ mg->mg_obj ) )
                        continue;
                    magic_ref++;
                    obj = q ? mg_clone_elem( aTHX_ mg->mg_obj, ctx, -1, rdepth, q ) : mg_clone_sv( aTHX_ mg->mg_obj, ctx, -1, rdepth );
                    obj_cloned = 1;
                    break;
                default:
                    obj = q ? mg_clone_elem( aTHX_ mg->mg_obj, ctx, -1, rdepth, q ) : mg_clone_sv( aTHX_ mg->mg_obj, ctx, -1, rdepth );
                    obj_cloned = 1;
                    break;
            }
        }

        {
            char* mg_ptr = mg->mg_ptr;
            U32 obj_rc = obj_cloned ? SvREFCNT( obj ) : 0;

            if( mg->mg_len >= 0 )
            {
                /* sv_magic() makes its own copy of mg_ptr with savepvn(). */
            }
            else if( mg->mg_len == HEf_SVKEY )
            {
                /* mg_ptr is an SV*; sv_magic() increments its refcount. */
            }
            else if( mg->mg_len == -1 && mg->mg_type == PERL_MAGIC_utf8 )
            {
                if( mg->mg_ptr )
                {
                    STRLEN* cache;
                    Newxz( cache, PERL_MAGIC_UTF8_CACHESIZE * 2, STRLEN );
                    Copy( mg->mg_ptr, cache, PERL_MAGIC_UTF8_CACHESIZE * 2, STRLEN );
                    mg_ptr = (char*)cache;
                }
            }
            else if( mg->mg_ptr != NULL )
            {
                if( obj_cloned )
                    SvREFCNT_dec( obj );
                croak( "Module::Generic: unsupported magic pointer while cloning (magic type '%c')", mg->mg_type );
            }

            sv_magic( clone, obj, mg->mg_type, mg_ptr, mg->mg_len );

            /* sv_magic() usually takes its own reference on obj, in which
             * case ours must be released. It does not in a few cases which
             * vary across perl releases, so we observe the refcount rather
             * than mirroring that list (see Clone 0.51). */
            if( obj_cloned && SvREFCNT( obj ) > obj_rc )
                SvREFCNT_dec( obj );
        }
    }
    if( has_qr && ( mg = mg_find( clone, PERL_MAGIC_qr ) ) )
        mg->mg_virtual = (MGVTBL*)NULL;
    return( magic_ref );
}

static void
mg_clone_av( pTHX_ AV* self, AV* clone, mg_clone_ctx* ctx, int depth, int rdepth )
{
    SV** svp;
    SV** dst;
    I32 arrlen = av_len( self );
    I32 i;
    int recur = depth > 0 ? depth - 1 : -1;

    if( arrlen < 0 )
        return;
    av_extend( clone, arrlen );
    dst = AvARRAY( clone );
    AvFILLp( clone ) = arrlen;
    for( i = 0; i <= arrlen; i++ )
    {
        svp = av_fetch( self, i, 0 );
        if( svp )
            dst[i] = mg_clone_sv( aTHX_ *svp, ctx, recur, rdepth );
    }
}

static void
mg_clone_hv( pTHX_ HV* self, HV* clone, mg_clone_ctx* ctx, int depth, int rdepth )
{
    HE* next;
    int recur = depth > 0 ? depth - 1 : -1;

    if( HvKEYS( self ) > 0 )
        hv_ksplit( clone, HvKEYS( self ) );
    hv_iterinit( self );
    while( ( next = hv_iternext( self ) ) )
    {
        I32 klen;
        char* kpv = hv_iterkey( next, &klen );
        SV* val = mg_clone_sv( aTHX_ hv_iterval( self, next ), ctx, recur, rdepth );
        if( HeKUTF8( next ) )
            klen = -klen;
        hv_store( clone, kpv, klen, val, HeHASH( next ) );
    }
}

/* Returns a new reference to the clone of ref.
 * depth: < 0 for unlimited, 0 to share ref instead of copying it, n > 0 to
 * copy n levels deep. rdepth is the current recursion depth. */
static SV*
mg_clone_sv( pTHX_ SV* ref, mg_clone_ctx* ctx, int depth, int rdepth )
{
    SV* clone;
    SV** seen;
    int visible;
    int magic_ref = 0;

    if( !ref )
        return( NULL );

    rdepth++;

    /* depth == 0 means share, and must win over the iterative fallback. */
    if( depth == 0 )
        return( SvREFCNT_inc( ref ) );

    if( mg_clone_is_dbi_handle( aTHX_ ref ) )
        return( mg_clone_share_dbi( aTHX_ ref, ctx ) );

    if( rdepth > MG_CLONE_MAX_DEPTH )
    {
        if( SvTYPE( ref ) == SVt_PVAV || SvTYPE( ref ) == SVt_PVHV )
            return( mg_clone_container_iterative( aTHX_ ref, ctx, depth, rdepth ) );
        if( SvROK( ref ) )
            return( mg_clone_rv_iterative( aTHX_ ref, ctx, depth, rdepth ) );
        switch( SvTYPE( ref ) )
        {
            case SVt_NULL:
            case SVt_IV:
            case SVt_NV:
            case SVt_PV:
            case SVt_PVIV:
            case SVt_PVNV:
            case SVt_PVMG:
                return( newSVsv( ref ) );
            default:
                break;
        }
        /* Types that cannot be deep-copied at any depth are shared. */
        return( SvREFCNT_inc( ref ) );
    }

    /* Only SVs reachable through several paths need tracking. Since perl
     * 5.10, weak back references of an HV live in its aux structure (SvOOK)
     * rather than in magic, hence the explicit check. */
    visible = ( SvREFCNT( ref ) > 1 ) || SvMAGICAL( ref ) || ( SvTYPE( ref ) == SVt_PVHV && SvOOK( ref ) );

    if( visible && ( seen = mg_clone_fetch( aTHX_ ctx, ref ) ) )
        return( SvREFCNT_inc( *seen ) );

    /* threads::shared tiedelem PVLVs are proxies to shared data: copy the
     * value through the magic to get a plain unshared scalar (Clone GH #18). */
    if( SvTYPE( ref ) == SVt_PVLV && SvMAGICAL( ref ) )
    {
        MAGIC* mg;
        for( mg = SvMAGIC( ref ); mg; mg = mg->mg_moremagic )
        {
            if( ( mg->mg_type == PERL_MAGIC_tiedelem || mg->mg_type == PERL_MAGIC_tiedscalar ) &&
                mg_clone_is_shared_tie( aTHX_ mg->mg_obj ) )
            {
                clone = newSVsv( ref );
                if( visible )
                    mg_clone_store( aTHX_ ctx, ref, clone );
                return( clone );
            }
        }
    }

    switch( SvTYPE( ref ) )
    {
        case SVt_NULL:
        case SVt_IV:
        case SVt_NV:
        case SVt_PV:
        case SVt_PVIV:
        case SVt_PVNV:
        case SVt_PVMG:
            clone = newSVsv( ref );
            break;
        case SVt_PVAV:
            clone = (SV*)newAV();
            break;
        case SVt_PVHV:
            clone = (SV*)newHV();
            break;
#if PERL_VERSION >= 38
        case SVt_PVOBJ:
            clone = newSV( 0 );
            sv_upgrade( clone, SVt_PVOBJ );
            ObjectFIELDS( clone ) = NULL;
            ObjectMAXFIELD( clone ) = -1;
            break;
#endif
#if PERL_VERSION >= 11
        case SVt_REGEXP:
#endif
        case SVt_PVLV:
        case SVt_PVCV:
        case SVt_PVGV:
        case SVt_PVFM:
        case SVt_PVIO:
            /* Not copyable: share the original. */
            clone = SvREFCNT_inc( ref );
            break;
        default:
            croak( "Module::Generic: unable to clone SV of unknown type 0x%x", (unsigned int)SvTYPE( ref ) );
    }

    if( ref != clone )
    {
        SAVEFREESV( clone );
        if( SvROK( clone ) )
            av_push( ctx->links, SvREFCNT_inc_simple_NN( clone ) );
    }

    /* Must happen before recursing, to handle circular references. */
    if( visible && ref != clone )
        mg_clone_store( aTHX_ ctx, ref, clone );

    if( ref == clone )
        return( clone );

    if( SvMAGICAL( ref ) )
        magic_ref = mg_clone_magic( aTHX_ ref, clone, ctx, rdepth, NULL );

    /* A tied container is managed by its tie object, cloned above. */
    if( magic_ref )
        return( SvREFCNT_inc( clone ) );

    if( SvTYPE( ref ) == SVt_PVHV )
    {
        mg_clone_hv( aTHX_ (HV*)ref, (HV*)clone, ctx, depth, rdepth );
    }
    else if( SvTYPE( ref ) == SVt_PVAV )
    {
        mg_clone_av( aTHX_ (AV*)ref, (AV*)clone, ctx, depth, rdepth );
    }
#if PERL_VERSION >= 38
    else if( SvTYPE( ref ) == SVt_PVOBJ )
    {
        SSize_t maxfield = ObjectMAXFIELD( ref );
        if( maxfield >= 0 )
        {
            SV** src_fields = ObjectFIELDS( ref );
            SV** dst_fields;
            int recur = depth > 0 ? depth - 1 : -1;
            SSize_t fi;
            /* Set the fields array before filling it, so a croak half way
             * leaves a consistent object that sv_clear can free. */
            Newxz( dst_fields, maxfield + 1, SV* );
            ObjectFIELDS( clone ) = dst_fields;
            ObjectMAXFIELD( clone ) = maxfield;
            for( fi = 0; fi <= maxfield; fi++ )
                dst_fields[fi] = src_fields[fi] ? mg_clone_sv( aTHX_ src_fields[fi], ctx, recur, rdepth ) : newSV( 0 );
        }
    }
#endif
    else if( SvROK( ref ) )
    {
        SV* referent = SvRV( ref );
        SV* new_referent;

        if( mg_clone_needs_delegation( referent ) )
        {
            /* The delegated RV already points to a blessed object: take its
             * referent and drop the temporary RV. */
            SV* tmp_rv = mg_clone_delegate( aTHX_ ref, ctx, depth, rdepth, NULL );
            new_referent = SvREFCNT_inc( SvRV( tmp_rv ) );
            SvREFCNT_dec( tmp_rv );
            SvREFCNT_dec( SvRV( clone ) );
            SvRV_set( clone, new_referent );
        }
        else
        {
            new_referent = mg_clone_sv( aTHX_ referent, ctx, depth, rdepth );
            SvREFCNT_dec( SvRV( clone ) );
            SvRV_set( clone, new_referent );
            if( SvOBJECT( referent ) )
            {
#if PERL_VERSION >= 38
                /* sv_bless rejects class stashes: set the stash directly. */
                if( SvTYPE( referent ) == SVt_PVOBJ )
                {
                    HV* const stash = (HV*)SvREFCNT_inc( SvSTASH( referent ) );
                    if( SvOBJECT( new_referent ) )
                        SvREFCNT_dec( SvSTASH( new_referent ) );
                    SvOBJECT_on( new_referent );
                    SvSTASH_set( new_referent, stash );
                }
                else
#endif
                sv_bless( clone, SvSTASH( referent ) );
            }
        }
        /* Weakening is deferred until the whole graph is built. */
        if( SvWEAKREF( ref ) )
            av_push( ctx->weakrefs, SvREFCNT_inc_simple_NN( clone ) );
    }
    return( SvREFCNT_inc( clone ) );
}

/* Drop the edges created by an unsuccessful clone before releasing the
 * context. This also breaks ordinary reference cycles in partial graphs. */
static void
mg_clone_abort( pTHX_ void* data )
{
    mg_clone_ctx* ctx = (mg_clone_ctx*)data;
    I32 i;
    if( !ctx->complete )
    {
        for( i = 0; i <= av_len( ctx->links ); i++ )
        {
            SV** slot = av_fetch( ctx->links, i, 0 );
            if( slot && SvROK( *slot ) && !SvMAGICAL( *slot ) && !SvREADONLY( *slot ) )
                sv_setsv( *slot, &PL_sv_undef );
        }
    }
    SvREFCNT_dec( (SV*)ctx->links );
    Safefree( ctx );
}

/* Entry point: returns a new reference to a deep clone of val. */
static SV*
mg_deep_clone( pTHX_ SV* val, int depth )
{
    mg_clone_ctx* ctx;
    SV* clone;
    I32 i;
    I32 len;

    ENTER;
    Newxz( ctx, 1, mg_clone_ctx );
    ctx->seen = newHV();
    ctx->weakrefs = newAV();
    ctx->links = newAV();
    /* Freed on LEAVE, or during unwinding if anything croaks. */
    SAVEFREESV( (SV*)ctx->seen );
    SAVEFREESV( (SV*)ctx->weakrefs );

    SAVEDESTRUCTOR_X( mg_clone_abort, ctx );
    clone = mg_clone_sv( aTHX_ val, ctx, depth, 0 );

    len = av_len( ctx->weakrefs );
    for( i = 0; i <= len; i++ )
    {
        SV** svp = av_fetch( ctx->weakrefs, i, 0 );
        if( svp && *svp && SvROK( *svp ) && !SvWEAKREF( *svp ) )
            sv_rvweaken( *svp );
    }
    ctx->complete = 1;
    LEAVE;
    return( clone );
}

/*
 * XS MODULE
 */

/*---------------------------------------------------------------------------
 * Module::Generic::File::Magic - Magic.xs
 *---------------------------------------------------------------------------*/
MODULE = Module::Generic    PACKAGE = Module::Generic::File::Magic

PROTOTYPES: DISABLE

#---------------------------------------------------------------------------
# BOOT block
# Executed once when Perl's DynaLoader loads this .so.
#
# Tries candidate sonames in order. If none loads, sets $BACKEND = "json"
# and returns, but no croak. The Perl layer detects this and uses the
# pure-Perl JSON backend.
#
# If dlopen succeeds but a required symbol is missing (corrupted or extremely
# old libmagic), we do croak, because that is a genuine installation problem
# that the user must fix.
#---------------------------------------------------------------------------
BOOT:
{
    static const char* candidates[] = {
        "libmagic.so.1",
        "libmagic.so",
        "libmagic.1.dylib",
        "libmagic.dylib",
        NULL
    };
    int   i;
    void* sym;

    for( i = 0; candidates[i] != NULL; i++ )
    {
        _libhandle = dlopen( candidates[i], RTLD_LAZY | RTLD_GLOBAL );
        if( _libhandle != NULL )
            break;
    }

    if( _libhandle == NULL )
    {
        /* libmagic not installed: degrade gracefully to JSON backend */
        _set_backend( aTHX_ "json" );
    }
    else
    {
        /* Resolve required symbols — croak on failure (corrupt install) */
        _fn_open       = (fn_magic_open)       _resolve( _libhandle, "magic_open"       );
        _fn_close      = (fn_magic_close)      _resolve( _libhandle, "magic_close"      );
        _fn_load       = (fn_magic_load)       _resolve( _libhandle, "magic_load"       );
        _fn_file       = (fn_magic_file)       _resolve( _libhandle, "magic_file"       );
        _fn_buffer     = (fn_magic_buffer)     _resolve( _libhandle, "magic_buffer"     );
        _fn_descriptor = (fn_magic_descriptor) _resolve( _libhandle, "magic_descriptor" );
        _fn_error      = (fn_magic_error)      _resolve( _libhandle, "magic_error"      );
        _fn_setflags   = (fn_magic_setflags)   _resolve( _libhandle, "magic_setflags"   );

        /* Verify all required symbols resolved */
        if(  !_fn_open || !_fn_close  || !_fn_load   || !_fn_file
          || !_fn_buffer || !_fn_descriptor || !_fn_error || !_fn_setflags )
        {
            Perl_croak( aTHX_
                "Module::Generic::File::Magic: one or more required libmagic "
                "symbols could not be resolved. Your libmagic installation "
                "may be corrupt.\ndlopen error: %s\n",
                dlerror()
            );
        }

        /* Resolve optional symbols; NULL is fine */
        _fn_getflags = (fn_magic_getflags) dlsym( _libhandle, "magic_getflags" );
        _fn_version  = (fn_magic_version)  dlsym( _libhandle, "magic_version"  );
        _fn_compile  = (fn_magic_compile)  dlsym( _libhandle, "magic_compile"  );
        _fn_check    = (fn_magic_check)    dlsym( _libhandle, "magic_check"    );
        _fn_list     = (fn_magic_list)     dlsym( _libhandle, "magic_list"     );

        _set_backend( aTHX_ "xs" );
    }
}

# Backend predicate

# magic_backend() -> "xs" | "json"
const char*
magic_backend()
  CODE:
    RETVAL = ( _libhandle != NULL ) ? "xs" : "json";
  OUTPUT:
    RETVAL

# XS backend functions
# All return undef / 0 when libmagic is absent; gated by magic_backend() in the Perl layer.

IV
magic_open( flags )
    int flags
  CODE:
    RETVAL = _fn_open ? (IV)( _fn_open( flags ) ) : 0;
  OUTPUT:
    RETVAL

void
magic_close( cookie )
    IV cookie
  CODE:
    if( _fn_close && cookie )
        _fn_close( (magic_t)(cookie) );

int
magic_load( cookie, filename )
    IV   cookie
    SV*  filename
  CODE:
    if( !_fn_load ) { RETVAL = -1; }
    else
    {
        const char* path = SvOK( filename ) ? SvPVbyte_nolen( filename ) : NULL;
        RETVAL = _fn_load( (magic_t)(cookie), path );
    }
  OUTPUT:
    RETVAL

SV*
magic_file( cookie, filename )
    IV          cookie
    const char* filename
  CODE:
    if( !_fn_file ) { RETVAL = &PL_sv_undef; }
    else
    {
        const char* result = _fn_file( (magic_t)(cookie), filename );
        RETVAL = result ? newSVpv( result, 0 ) : &PL_sv_undef;
    }
  OUTPUT:
    RETVAL

SV*
magic_buffer( cookie, buffer )
    IV   cookie
    SV*  buffer
  CODE:
    if( !_fn_buffer ) { RETVAL = &PL_sv_undef; }
    else
    {
        STRLEN      len;
        const char* ptr    = SvPVbyte( buffer, len );
        const char* result = _fn_buffer( (magic_t)(cookie), (const void*)ptr, (size_t)len );
        RETVAL = result ? newSVpv( result, 0 ) : &PL_sv_undef;
    }
  OUTPUT:
    RETVAL

SV*
magic_descriptor( cookie, fd )
    IV  cookie
    int fd
  CODE:
    if( !_fn_descriptor ) { RETVAL = &PL_sv_undef; }
    else
    {
        const char* result = _fn_descriptor( (magic_t)(cookie), fd );
        RETVAL = result ? newSVpv( result, 0 ) : &PL_sv_undef;
    }
  OUTPUT:
    RETVAL

SV*
magic_error( cookie )
    IV cookie
  CODE:
    if( !_fn_error ) { RETVAL = &PL_sv_undef; }
    else
    {
        const char* msg = _fn_error( (magic_t)(cookie) );
        RETVAL = msg ? newSVpv( msg, 0 ) : &PL_sv_undef;
    }
  OUTPUT:
    RETVAL

int
magic_setflags( cookie, flags )
    IV  cookie
    int flags
  CODE:
    RETVAL = _fn_setflags ? _fn_setflags( (magic_t)(cookie), flags ) : -1;
  OUTPUT:
    RETVAL

SV*
magic_getflags( cookie )
    IV cookie
  CODE:
    RETVAL = ( _fn_getflags && cookie )
        ? newSViv( _fn_getflags( (magic_t)(cookie) ) )
        : &PL_sv_undef;
  OUTPUT:
    RETVAL

SV*
magic_version()
  CODE:
    RETVAL = _fn_version ? newSViv( _fn_version() ) : &PL_sv_undef;
  OUTPUT:
    RETVAL

SV*
magic_compile( cookie, filename )
    IV  cookie
    SV* filename
  CODE:
    if( !_fn_compile ) { RETVAL = &PL_sv_undef; }
    else
    {
        const char* path = SvOK( filename ) ? SvPVbyte_nolen( filename ) : NULL;
        RETVAL = newSViv( _fn_compile( (magic_t)(cookie), path ) );
    }
  OUTPUT:
    RETVAL

SV*
magic_check( cookie, filename )
    IV  cookie
    SV* filename
  CODE:
    if( !_fn_check ) { RETVAL = &PL_sv_undef; }
    else
    {
        const char* path = SvOK( filename ) ? SvPVbyte_nolen( filename ) : NULL;
        RETVAL = newSViv( _fn_check( (magic_t)(cookie), path ) );
    }
  OUTPUT:
    RETVAL

SV*
magic_list( cookie, filename )
    IV  cookie
    SV* filename
  CODE:
    if( !_fn_list ) { RETVAL = &PL_sv_undef; }
    else
    {
        const char* path = SvOK( filename ) ? SvPVbyte_nolen( filename ) : NULL;
        RETVAL = newSViv( _fn_list( (magic_t)(cookie), path ) );
    }
  OUTPUT:
    RETVAL

# Availability predicates for optional symbols

int
magic_has_getflags()
  CODE:
    RETVAL = ( _fn_getflags != NULL ) ? 1 : 0;
  OUTPUT:
    RETVAL

int
magic_has_version()
  CODE:
    RETVAL = ( _fn_version != NULL ) ? 1 : 0;
  OUTPUT:
    RETVAL

int
magic_has_compile()
  CODE:
    RETVAL = ( _fn_compile != NULL ) ? 1 : 0;
  OUTPUT:
    RETVAL

int
magic_has_check()
  CODE:
    RETVAL = ( _fn_check != NULL ) ? 1 : 0;
  OUTPUT:
    RETVAL

int
magic_has_list()
  CODE:
    RETVAL = ( _fn_list != NULL ) ? 1 : 0;
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# Module::Generic utility methods
#
# XS implementations of the most frequently called type-inspection helpers.
# Moving them here eliminates Perl dispatch overhead and the temporary
# allocations created by the Perl call stack on every invocation.
#
# These are installed in Module::Generic and inherited by all subclasses via
# the normal @ISA mechanism; no changes needed in subclasses.
# ---------------------------------------------------------------------------

MODULE = Module::Generic    PACKAGE = Module::Generic

PROTOTYPES: DISABLE

# ---------------------------------------------------------------------------
# _deep_clone( $self, $val, [ $depth ] )
#
# Returns a deep clone of $val. $depth is optional: a negative or undefined
# value means unlimited, 0 returns $val itself, and n > 0 copies n levels.
#
# Objects holding opaque XS state (PERL_MAGIC_ext) are cloned by calling their
# own clone() method; if their class has none, this croaks.
# See the header of the deep cloning engine above for details.
# ---------------------------------------------------------------------------

SV*
_deep_clone( self, ... )
    SV* self
  PREINIT:
    SV* val;
    int depth = -1;
  CODE:
    val = mg_get_sv_arg( 1, items, &ST(0) );
    if( items > 2 && SvOK( ST(2) ) )
        depth = (int)SvIV( ST(2) );
    RETVAL = mg_deep_clone( aTHX_ val, depth );
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _get_args_as_array( $self, @args )
#
# If called with a single arrayref argument, returns it directly.
# Otherwise wraps all arguments in a new arrayref.
# Returns [] if no arguments provided.
# ---------------------------------------------------------------------------

SV*
_get_args_as_array( self, ... )
    SV* self
  PREINIT:
    AV* av;
    I32 i;
  CODE:
    if( items <= 1 )
    {
        /* No args: return [] */
        RETVAL = newRV_noinc( (SV*)newAV() );
    }
    else if( items == 2 &&
             SvROK( ST(1) ) &&
             SvTYPE( SvRV( ST(1) ) ) == SVt_PVAV )
    {
        /* Single arrayref argument: return it directly.
         * No SvOK check: mirrors _is_array which does not require SvOK,
         * and blessed arrayrefs may not have scalar-value flags set. */
        RETVAL = SvREFCNT_inc( ST(1) );
    }
    else
    {
        /* Multiple args (or single non-arrayref): wrap in new arrayref.
         * Use newSVsv() to copy each SV rather than SvREFCNT_inc() so that
         * the array holds independent mutable copies, not read-only aliases
         * to the Perl call stack, thus mirroring Perl's [ @_ ] behaviour. */
        av = newAV();
        av_extend( av, items - 2 );
        for( i = 1; i < items; i++ )
        {
            av_store( av, i - 1, newSVsv( ST(i) ) );
        }
        RETVAL = newRV_noinc( (SV*)av );
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_array( $self, $val )
#
# Returns true if reftype($val) eq 'ARRAY'.
# Uses SvTYPE() directly; one integer comparison, no string allocation.
# ---------------------------------------------------------------------------

int
_is_array( self, ... )
    SV* self
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        RETVAL = ( SvROK( val ) && SvTYPE( SvRV( val ) ) == SVt_PVAV ) ? 1 : 0;
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_class_loaded_xs( $self, $class )
#
# XS implementation of Module::Generic::_is_class_loaded.
#
# Detection order:
#
#   1. Validate class name syntax.
#   2. Check %INC for the corresponding .pm file.
#   3. Check the package stash for loading markers.
#
# Unlike gv_stashpv(..., GV_ADD), this implementation never autovivifies
# namespaces and therefore cannot accidentally create packages while
# testing for their existence.
#
# Returns:
#
#     1  Class appears loaded.
#     0  Class does not appear loaded.
#
# This function is intended as a fast XS replacement for the Perl-level
# implementation and follows the same semantics as closely as possible.
# ---------------------------------------------------------------------------

int
_is_class_loaded_xs( self, ... )
    SV* self
  PREINIT:
    SV* klass;
    const char* name;
    STRLEN len;
    HV* stash;
  CODE:
    if( items < 2 )
    {
        RETVAL = 0;
    }
    else
    {
        klass = mg_get_sv_arg( 1, items, &ST(0) );

        if( !mg_is_valid_class_name( aTHX_ klass, &name, &len ) )
        {
            RETVAL = 0;
        }
        else if( mg_inc_has_class( aTHX_ name, len ) )
        {
            RETVAL = 1;
        }
        else
        {
            stash = gv_stashpvn( name, (U32)len, 0 );

            if( stash && mg_stash_has_loaded_markers( aTHX_ stash ) )
            {
                RETVAL = 1;
            }
            else
            {
                RETVAL = 0;
            }
        }
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_code( $self, $val )
#
# Returns true if $val is a CODE reference (blessed or not).
# Uses ref() semantics: blessed coderefs also return true.
# ---------------------------------------------------------------------------

int
_is_code( self, ... )
    SV* self
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        /* SvROK alone (without SvOK) handles blessed coderefs correctly.
         * SvOK fails on blessed refs because they lack scalar-value flags.
         * Mirrors Scalar::Util::reftype($val) eq 'CODE'. */
        RETVAL = ( SvROK( val ) && SvTYPE( SvRV( val ) ) == SVt_PVCV ) ? 1 : 0;
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_glob( $self, $val )
#
# Returns true if reftype($val) eq 'GLOB'.
# ---------------------------------------------------------------------------

int
_is_glob( self, ... )
    SV* self
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        /* Mirrors Scalar::Util::reftype($val) eq 'GLOB'. */
        RETVAL = ( SvROK( val ) && SvTYPE( SvRV( val ) ) == SVt_PVGV ) ? 1 : 0;
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_hash( $self, $val, $strict? )
#
# Returns true if reftype($val) eq 'HASH'.
# Optional third argument 'strict': if defined and eq 'strict', only unblessed
# hashrefs return true (mirrors ref($val) eq 'HASH').
# ---------------------------------------------------------------------------

int
_is_hash( self, ... )
    SV* self
  PREINIT:
    SV* rv;
    int strict;
    STRLEN len;
    const char* opt;
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        if( !SvROK( val ) )
        {
            RETVAL = 0;
        }
        else
        {
            rv = SvRV( val );
            if( SvTYPE( rv ) != SVt_PVHV )
            {
                RETVAL = 0;
            }
            else
            {
                /* Strict mode is requested only when the option is the string
                   'strict' or its alias 'native', mirroring ref($val) eq 'HASH'
                   (unblessed only). Any other value, or no option at all, falls back
                   to reftype($val) eq 'HASH' (blessed or unblessed). Both keywords are
                   six bytes, so the length is checked first to avoid a needless compare. */
                strict = 0;
                if( items > 2 && SvOK( ST(2) ) )
                {
                    opt = SvPV( ST(2), len );
                    if( len == 6 && ( memEQ( opt, "strict", 6 ) || memEQ( opt, "native", 6 ) ) )
                    {
                        strict = 1;
                    }
                }
                RETVAL = strict ? ( SvOBJECT( rv ) ? 0 : 1 ) : 1;
            }
        }
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_integer( $self, $val )
#
# Returns true if $val is a plain scalar matching /^[+-]?\d+$/.
# We use the Perl regex engine via pregexec for correctness and Unicode
# safety, but avoid the overhead of compiling the pattern each call by using
# a static compiled regexp.
# ---------------------------------------------------------------------------

int
_is_integer( self, ... )
    SV* self
  PREINIT:
    STRLEN len;
    const char* s;
    const char* p;
    const char* end;
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        if( !SvOK( val ) )
        {
            RETVAL = 0;
        }
        else
        {
            /* Use SvPV macro rather than sv_2pv_flags directly. On perl < 5.18
             * (at least 5.16 confirmed), calling sv_2pv_flags on a pure SVt_PV scalar
             * returns an empty string instead of the actual PV. The SvPV macro has a
             * fast path that reads SvPVX/SvCUR directly when the POK flag is set,
             * avoiding the buggy code path entirely. */
            s = SvPV( val, len );
            if( len == 0 )
            {
                RETVAL = 0;
            }
            else
            {
                p   = s;
                end = s + len;
                if( *p == '+' || *p == '-' )
                    p++;
                if( p >= end )
                {
                    RETVAL = 0;
                }
                else
                {
                    RETVAL = 1;
                    while( p < end )
                    {
                        if( *p < '0' || *p > '9' )
                        {
                            RETVAL = 0;
                            break;
                        }
                        p++;
                    }
                }
            }
        }
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_number( $self, $val )
#
# Returns true only if $val carries actual numeric flags (SVf_IOK or SVf_NOK),
# i.e. it was produced as a number, not merely looks like one.
# This is exactly what the Perl implementation does via B::svref_2object, but
# without the overhead of loading B or calling into it.
# ---------------------------------------------------------------------------

int
_is_number( self, ... )
    SV* self
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        /* Mirrors: !defined($v) -> 0, ref($v) -> 0
         * SvOK: correct here since val is a plain scalar, not a ref.
         * SVf_IOK/SVf_NOK: mirrors B::SVf_IOK()|B::SVf_NOK() flags check. */
        if( !SvOK( val ) || SvROK( val ) )
        {
            RETVAL = 0;
        }
        else
        {
            /* SVf_IOK: integer value is valid; SVf_NOK: float value is valid */
            RETVAL = ( SvFLAGS( val ) & ( SVf_IOK | SVf_NOK ) ) ? 1 : 0;
        }
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_object( $self, $val )
#
# Returns true if $val is a blessed reference, which is equivalent to
# Scalar::Util::blessed($val), but without the Perl dispatch overhead.
# ---------------------------------------------------------------------------

int
_is_object( self, ... )
    SV* self
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        /* Mirrors Scalar::Util::blessed($val) in boolean context: 1 if blessed, 0 otherwise. */
        RETVAL = ( SvROK( val ) && SvOBJECT( SvRV( val ) ) ) ? 1 : 0;
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_overloaded( $self, $val )
#
# Returns true if $val is a blessed object that has any overloading.
# Equivalent to overload::Overloaded($val).
# HvAMAGIC(stash) checks SVf_AMAGIC (0x10000000) on the stash HV, which Perl
# sets automatically when a package installs overload methods.
# ---------------------------------------------------------------------------

int
_is_overloaded( self, ... )
    SV* self
  PREINIT:
    HV*  stash;
    GV*  gv;
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        if( !SvROK( val ) || !SvOBJECT( SvRV( val ) ) )
        {
            RETVAL = 0;
        }
        else
        {
            stash = SvSTASH( SvRV( val ) );
            if( !stash )
            {
                RETVAL = 0;
            }
            else
            {
                /* gv_fetchmeth_pvn was added in perl 5.15.4 (became public in 5.16).
                 * On older perls, fall back to gv_fetchmeth, which has been available
                 * since perl 5.0 but lacks UTF-8 and flag support. For looking up the
                 * "()" overload marker, the simpler API is sufficient. */
#if PERL_VERSION >= 16
                gv = gv_fetchmeth_pvn( stash, "()", 2, -1, 0 );
#else
                gv = gv_fetchmeth( stash, "()", 2, -1 );
#endif
                RETVAL = ( gv && isGV( gv ) ) ? 1 : 0;
            }
        }
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _is_scalar( $self, $val )
#
# Returns true if reftype($val) eq 'SCALAR' or 'REF'.
# A reference to a plain scalar has type SVt_PVMG or lower in older perls,
# and SVt_IV/SVt_PV on newer ones. The reliable test is: it's a ref, it's
# not AV/HV/CV/GV/FM/IO, and it's not overloaded (which would be PVMG+BLESS).
# We mirror Scalar::Util::reftype: returns true for \$scalar and \$ref.
# ---------------------------------------------------------------------------

int
_is_scalar( self, ... )
    SV* self
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        /* Mirrors Scalar::Util::reftype($val) eq 'SCALAR'.
         * reftype returns 'SCALAR' when the referent is a plain scalar,
         * and 'REF' when the referent is itself a reference.
         * The distinction in XS: SvROK(SvRV(val)) is true for REF, false for SCALAR. */
        RETVAL = ( SvROK( val ) && !SvROK( SvRV( val ) ) &&
                   SvTYPE( SvRV( val ) ) != SVt_PVAV &&
                   SvTYPE( SvRV( val ) ) != SVt_PVHV &&
                   SvTYPE( SvRV( val ) ) != SVt_PVCV &&
                   SvTYPE( SvRV( val ) ) != SVt_PVGV &&
                   SvTYPE( SvRV( val ) ) != SVt_PVFM &&
                   SvTYPE( SvRV( val ) ) != SVt_PVIO ) ? 1 : 0;
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _obj2h( $self )
#
# Returns the underlying hash for an object, for direct field access.
# Hot path (blessed HASH ref) is a single SvREFCNT_inc; effectively free.
#
# Mirrors the Perl original:
#   HASH ref  -> return $self as-is
#   GLOB ref  -> return reference to its hash slot
#   non-ref   -> build minimal { debug, verbose, error } hash blessed into $self
#   other     -> return {}
# ---------------------------------------------------------------------------

SV*
_obj2h( self )
    SV* self
  PREINIT:
    SV* rv;
    U32 type;
  CODE:
    if( !SvROK( self ) )
    {
        /* Package->method call: mirrors the Perl non-ref branch.
         * Builds { debug => $Pkg::DEBUG, verbose => $Pkg::VERBOSE, error => $Pkg::ERROR }
         * blessed into the package. Uses get_sv() with the fully-qualified name
         * to mirror ${ "${class}::VAR" } semantics. */
        HV*    hash  = newHV();
        STRLEN pkg_len;
        char*  pkg   = SvPV( self, pkg_len );
        HV*    stash = gv_stashpvn( pkg, (U32)pkg_len, GV_ADD );
        SV*    tmp;
        char   varname[512];

        /* $Package::DEBUG */
        snprintf( varname, sizeof(varname), "%.*s::DEBUG", (int)pkg_len, pkg );
        tmp = get_sv( varname, 0 );
        hv_stores( hash, "debug",   tmp ? SvREFCNT_inc(tmp) : newSViv(0) );

        /* $Package::VERBOSE */
        snprintf( varname, sizeof(varname), "%.*s::VERBOSE", (int)pkg_len, pkg );
        tmp = get_sv( varname, 0 );
        hv_stores( hash, "verbose", tmp ? SvREFCNT_inc(tmp) : newSViv(0) );

        /* $Package::ERROR */
        snprintf( varname, sizeof(varname), "%.*s::ERROR", (int)pkg_len, pkg );
        tmp = get_sv( varname, 0 );
        hv_stores( hash, "error",   tmp ? SvREFCNT_inc(tmp) : newSViv(0) );

        RETVAL = sv_bless( newRV_noinc( (SV*)hash ), stash );
    }
    else
    {
        rv   = SvRV( self );
        type = SvTYPE( rv );

        if( type == SVt_PVHV )
        {
            /* Blessed or plain HASH — the common case, return self directly */
            RETVAL = SvREFCNT_inc( self );
        }
        else if( type == SVt_PVGV )
        {
            /* GLOB — return a reference to its hash slot */
            HV* hv = GvHV( (GV*)rv );
            if( !hv )
            {
                hv = newHV();
                GvHV( (GV*)rv ) = hv;
            }
            RETVAL = newRV_inc( (SV*)hv );
        }
        else
        {
            /* Anything else — return an empty hashref */
            RETVAL = newRV_noinc( (SV*)newHV() );
        }
    }
  OUTPUT:
    RETVAL

# ---------------------------------------------------------------------------
# _refaddr( $self, $val )
#
# Returns the memory address of the referent of $val as an unsigned integer,
# equivalent to Scalar::Util::refaddr($val).
# ---------------------------------------------------------------------------

SV*
_refaddr( self, ... )
    SV* self
  CODE:
    {
        SV* val = mg_get_sv_arg( 1, items, &ST(0) );
        /* Mirrors Scalar::Util::refaddr($val): undef for non-refs, memory address of
         * the referent for refs. */
        if( !SvROK( val ) )
        {
            RETVAL = &PL_sv_undef;
        }
        else
        {
            RETVAL = newSVuv( PTR2UV( SvRV( val ) ) );
        }
    }
  OUTPUT:
    RETVAL
