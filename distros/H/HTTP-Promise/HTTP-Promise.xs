/*---------------------------------------------------------------------------
 * HTTP::Promise - HTTP-Promise.xs
 * Version v0.1.0
 * Copyright(c) 2026 DEGUEST Pte. Ltd.
 * Author: Jacques Deguest <jack@deguest.jp>
 * Created  2026/12/15
 * Modified 2026/12/15
 *
 * XS implementations of native header storage primitives for HTTP::Promise.
 *
 * This program is free software; you can redistribute  it  and/or  modify  it
 * under the same terms as Perl itself.
 *---------------------------------------------------------------------------*/
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"

/*-------------------------------------------------------------------
 * http_promise_fields( fields )
 *
 * The header store is an ordinary Perl HV of AV references. No
 * opaque pointer, custom capacity counter or magic destructor is
 * needed.
 *-------------------------------------------------------------------*/
static HV *
http_promise_fields(pTHX_ SV *fields)
{
    if( !SvROK(fields) || SvTYPE(SvRV(fields)) != SVt_PVHV )
        croak("Invalid HTTP::Promise header storage");
    return (HV *)SvRV(fields);
}

/*-------------------------------------------------------------------
 * http_promise_token_char( c )
 *
 * Check whether a byte belongs to the ASCII HTTP field-name token
 * alphabet. Reject spaces, control characters and non-ASCII bytes.
 *-------------------------------------------------------------------*/
static int
http_promise_token_char(unsigned char c)
{
    if( (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') )
        return 1;
    switch(c)
    {
        case '!': case '#': case '$': case '%': case '&': case '\'':
        case '*': case '+': case '-': case '.': case '^': case '_':
        case '`': case '|': case '~':
            return 1;
        default:
            return 0;
    }
}

/*
 * XS MODULE
 */

/*---------------------------------------------------------------------------
 * HTTP::Promise::Headers - HTTP-Promise.xs
 *---------------------------------------------------------------------------*/
MODULE = HTTP::Promise    PACKAGE = HTTP::Promise::Headers
PROTOTYPES: DISABLE

#---------------------------------------------------------------------------
# _header_key( name )
#
# Validate an HTTP field name and return its lower-case ASCII key, mapping
# underscores to hyphens for compatibility with the Perl API.
# Return undef for an empty or invalid name.
#---------------------------------------------------------------------------
SV *
_header_key(self, name)
    SV *self
    SV *name
  PREINIT:
    STRLEN len, i;
    const unsigned char *src;
    char *dst;
  CODE:
    PERL_UNUSED_ARG(self);
    SvGETMAGIC(name);
    RETVAL = &PL_sv_undef;
    if( SvOK(name) )
    {
        src = (const unsigned char *)SvPV(name, len);
        if( len )
        {
            for( i = 0; i < len && http_promise_token_char(src[i]); ++i ) {}
            if( i == len )
            {
                RETVAL = newSVpvn((const char *)src, len);
                dst = SvPVX(RETVAL);
                for( i = 0; i < len; ++i )
                {
                    unsigned char c = (unsigned char)dst[i];
                    dst[i] = c == '_' ? '-' : (c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c);
                }
            }
        }
    }
  OUTPUT:
    RETVAL

#---------------------------------------------------------------------------
# _header_lookup( fields, key )
#
# Retrieve the array reference of values for a normalised field name.
# Return undef if the field is absent. Copy the reference so that the
# caller retains ownership independently of subsequent hash updates.
#---------------------------------------------------------------------------
SV *
_header_lookup(fields, key)
    SV *fields
    SV *key
  PREINIT:
    HE *entry;
  CODE:
    entry = hv_fetch_ent(http_promise_fields(aTHX_ fields), key, 0, 0);
    RETVAL = entry ? newSVsv(HeVAL(entry)) : &PL_sv_undef;
  OUTPUT:
    RETVAL

#---------------------------------------------------------------------------
# _header_store( fields, key, values )
#
# Store or replace the array reference for a normalised field name.
# An undefined value removes the field. The Perl hash owns its reference
# and releases the previous value when replaced or removed.
#---------------------------------------------------------------------------
void
_header_store(fields, key, values)
    SV *fields
    SV *key
    SV *values
  PREINIT:
    HV *hv;
    SV *copy;
  CODE:
    hv = http_promise_fields(aTHX_ fields);
    if( !SvOK(values) )
    {
        (void)hv_delete_ent(hv, key, G_DISCARD, 0);
    }
    else
    {
        if( !SvROK(values) || SvTYPE(SvRV(values)) != SVt_PVAV )
            croak("Invalid HTTP::Promise header value array");
        copy = newSVsv(values);
        if( !hv_store_ent(hv, key, copy, 0) )
        {
            SvREFCNT_dec(copy);
            croak("Could not store HTTP::Promise header values");
        }
    }
