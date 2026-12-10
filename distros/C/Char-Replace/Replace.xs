/*
*
* Copyright (c) 2018, cPanel, LLC.
* All rights reserved.
* http://cpanel.net
*
* This is free software; you can redistribute it and/or modify it under the
* same terms as Perl itself.
*
*/

#define PERL_NO_GET_CONTEXT
#include <EXTERN.h>
#include <perl.h>
#include <XSUB.h>
#include "ppport.h"

#define IS_SPACE(c) ((c) == ' ' || (c) == '\n' || (c) == '\r' || (c) == '\t' || (c) == '\f' || (c) == '\v')

/*
 * UTF8_SEQ_LEN: given a lead byte c (>= 0x80), return the expected
 * number of bytes in the UTF-8 sequence.  Continuation bytes (0x80-0xBF)
 * return 1 (copy-as-is).
 */
#define UTF8_SEQ_LEN(c) \
  ( (c) >= 0xFC ? 6 : \
    (c) >= 0xF8 ? 5 : \
    (c) >= 0xF0 ? 4 : \
    (c) >= 0xE0 ? 3 : \
    (c) >= 0xC0 ? 2 : 1 )

#define IS_CODEREF(sv) (SvROK(sv) && SvTYPE(SvRV(sv)) == SVt_PVCV)
#define PROPAGATE_TAINT(from, to) do { if (SvTAINTED(from)) SvTAINTED_on(to); } while (0)

/*
 * SHOULD_TRIM: check whether a byte should be trimmed.
 * When trim_set is non-NULL, use the 256-byte lookup table.
 * When trim_set is NULL, fall back to IS_SPACE (default whitespace).
 */
#define SHOULD_TRIM(c, trim_set) ((trim_set) ? (trim_set)[(unsigned char)(c)] : IS_SPACE(c))

/* croak_sv compatibility for Perl < 5.18 is now provided by ppport.h */

SV *_replace_str( pTHX_ SV *sv, SV *map );
SV *_trim_sv( pTHX_ SV *sv, const char *trim_set );
IV _replace_inplace( pTHX_ SV *sv, SV *map );
IV _trim_inplace( pTHX_ SV *sv, const char *trim_set );
SV *_compile_map( pTHX_ SV *map );

#ifndef UNLIKELY
#define UNLIKELY(cond) (cond)
#endif

/* HOLD_ARG: the Perl stack holds no references, so take one for the call
 * before any FETCH (on another argument) can free this one */
#define HOLD_ARG(sv) sv_2mortal( SvREFCNT_inc_simple_NN( sv ) )

#define COMPILED_MAP_CLASS "Char::Replace::CompiledMap"
#define COMPILED_MAP_SIZE  256

/*
 * _is_compiled_map: if map is a Char::Replace::CompiledMap object, copy its
 * table into out (a FETCH on the input cannot free the copy) and return out.
 * Returns NULL otherwise.
 */
static inline char *_is_compiled_map(pTHX_ SV *map, char out[COMPILED_MAP_SIZE]) {
  if ( map && SvROK(map) && sv_isobject(map)
    && sv_derived_from(map, COMPILED_MAP_CLASS) ) {
    SV *inner = SvRV(map);
    if ( SvPOK(inner) && SvCUR(inner) == COMPILED_MAP_SIZE ) {
      Copy(SvPVX(inner), out, COMPILED_MAP_SIZE, char);
      return out;
    }
  }
  return NULL;
}

/*
 * _map_av: return the array behind a map ref, or NULL when map is not an
 * array ref.  Croaks on a tied array (AvARRAY is not the tied data).
 */
static AV *_map_av(pTHX_ SV *map) {
  AV *av;
  if ( !map || !SvROK(map) || SvTYPE(SvRV(map)) != SVt_PVAV )
    return NULL;
  av = (AV *)SvRV(map);
  if ( SvRMAGICAL(av) && mg_find((SV *)av, PERL_MAGIC_tied) )
    croak("Char::Replace: tied map is not supported");
  return av;
}

/*
 * _build_trim_set: populate a 256-byte boolean lookup table from a
 * charset string. Each byte in the charset marks a character to trim.
 * The table is zeroed first, then set to 1 for each byte in chars.
 */
static void _build_trim_set( const char *chars, STRLEN chars_len, char trim_set[256] ) {
  STRLEN i;
  memset(trim_set, 0, 256);
  for ( i = 0; i < chars_len; ++i )
    trim_set[(unsigned char) chars[i]] = 1;
}

/*
 * ensure_buffer_space: grow the buffer so that index `needed` is writable
 * (doubling, or exactly needed + 1 once doubling would overflow).
 * Returns the updated string pointer (SvGROW may relocate).
 */
static inline char *ensure_buffer_space(pTHX_ SV *sv, STRLEN *str_size, STRLEN needed) {
  if (*str_size <= needed) {
    if (needed + 1 == 0)
      croak_memory_wrap();
    while (*str_size <= needed) {
      if (*str_size > ((STRLEN)-1) / 2) {
        *str_size = needed + 1;
        break;
      }
      *str_size *= 2;
    }
    SvGROW(sv, *str_size);
  }
  return SvPVX(sv);
}

/*
 * has_high_byte: whether any of the n bytes at s is >= 0x80.
 */
static inline int has_high_byte(const char *s, STRLEN n) {
  STRLEN k;
  for ( k = 0; k < n; ++k )
    if ( (unsigned char) s[k] >= 0x80 )
      return 1;
  return 0;
}

/*
 * put_bytes: write s[0..n) at index ix of reply's buffer (n >= 1), each byte
 * >= 0x80 as two UTF-8 bytes when upgrade is set; grows the buffer (room for
 * a NUL after).
 * Returns the index of the last byte written.
 */
static STRLEN put_bytes(pTHX_ SV *reply, STRLEN ix,
                        const char *s, STRLEN n, int upgrade) {
  STRLEN k, out = n;
  STRLEN size = SvLEN(reply);
  char *str;
  if ( upgrade ) {
    for ( k = 0; k < n; ++k )
      if ( (unsigned char) s[k] >= 0x80 )
        ++out;
  }
  str = ensure_buffer_space(aTHX_ reply, &size, ix + out);
  for ( k = 0; k < n; ++k ) {
    unsigned char b = (unsigned char) s[k];
    if ( upgrade && b >= 0x80 ) {
      str[ix++] = (char) (0xC0 | (b >> 6));
      str[ix++] = (char) (0x80 | (b & 0x3F));
    } else {
      str[ix++] = (char) b;
    }
  }
  return ix - 1;
}

/*
 * put_pv: write a replacement string at index ix like put_bytes.  A UTF-8
 * replacement with non-ASCII bytes first upgrades a byte output (SvUTF8 of
 * reply tracks the output); a byte replacement into a UTF-8 output is upgraded.
 */
static STRLEN put_pv(pTHX_ SV *reply, STRLEN ix,
                     const char *s, STRLEN n, int s_utf8) {
  if ( s_utf8 && !SvUTF8(reply) && has_high_byte(s, n) ) {
    SvPVX(reply)[ix] = '\0';
    SvCUR_set(reply, ix);
    sv_utf8_upgrade(reply);
    ix = SvCUR(reply);
  }
  return put_bytes(aTHX_ reply, ix, s, n, SvUTF8(reply) && !s_utf8);
}

/*
 * _build_fast_map: populate a 256-byte identity lookup table, then
 * overwrite entries according to the Perl map array.
 *
 * Returns 1 if every map entry is a 1:1 byte replacement (fast-path
 * eligible).  Returns 0 if any entry requires expansion, deletion,
 * or is otherwise incompatible — the caller should fall through to
 * the general path.
 */
static int _build_fast_map( pTHX_ char fast_map[256], SV **ary, SSize_t map_top ) {
  int ix;
  SSize_t scan_top = map_top < 255 ? map_top : 255;

  for ( ix = 0; ix < 256; ++ix )
    fast_map[ix] = (char) ix;

  for ( ix = 0; ix <= scan_top; ++ix ) {
    SV *entry;
    if ( !ary[ix] )
      continue;
    entry = ary[ix];
    /* tied/magical entry: reading it runs Perl code */
    if ( SvGMAGICAL( entry ) )
      return 0;
    if ( SvPOK( entry ) ) {
      STRLEN slen;
      char *pv = SvPV( entry, slen );
      if ( slen == 1 ) {
        fast_map[ix] = pv[0];
      } else {
        return 0;
      }
    } else if ( SvIOK( entry ) || SvNOK( entry ) ) {
      IV val = SvIV( entry );
      if ( val >= 0 && val <= 255 ) {
        fast_map[ix] = (char) val;
      }
      /* out-of-range: keep identity (already set) */
    }
    /* code ref: not eligible for fast path */
    else if ( IS_CODEREF( entry ) ) {
      return 0;
    }
    /* undef/other: identity (already set) */
  }
  return 1;
}

SV *_trim_sv( pTHX_ SV *sv, const char *trim_set ) {
  STRLEN len;
  char *str = SvPV_nomg(sv, len);
  char *end;
  SV *reply;
  int is_utf8 = SvUTF8(sv) ? 1 : 0;

  if ( len == 0 ) {
    reply = newSVpvn_flags( str, 0, SvUTF8(sv) );
    PROPAGATE_TAINT(sv, reply);
    return reply;
  }

  end = str + len - 1;

  /* Skip trim characters at front.
   * UTF-8 safety: bytes >= 0x80 are part of multi-byte sequences
   * and must not be trimmed individually. */
  while ( len > 0
          && !(is_utf8 && (unsigned char)*str >= 0x80)
          && SHOULD_TRIM( *str, trim_set ) ) {
    ++str;
    --len;
  }

  /* Trim at end.
   * UTF-8 safety: same guard — stop if we hit a multi-byte byte. */
  while ( end > str
          && !(is_utf8 && (unsigned char)*end >= 0x80)
          && SHOULD_TRIM( *end, trim_set ) ) {
    end--;
    --len;
  }

  reply = newSVpvn_flags( str, len, SvUTF8(sv) );
  PROPAGATE_TAINT(sv, reply);
  return reply;
}

/*
 * _trim_inplace: remove leading and trailing whitespace from an SV
 * in place (no allocation).
 *
 * Returns the total number of whitespace bytes removed.
 * Uses sv_chop() to advance past leading whitespace efficiently,
 * and adjusts SvCUR for trailing whitespace.
 */
IV _trim_inplace( pTHX_ SV *sv, const char *trim_set ) {
  STRLEN len;
  char *str;
  char *end;
  STRLEN lead = 0;
  STRLEN trail = 0;
  int is_utf8;

  SvPV_force_nomg_nolen(sv);
  str = SvPVX(sv);
  len = SvCUR(sv);
  is_utf8 = SvUTF8(sv) ? 1 : 0;

  if ( len == 0 )
    return 0;

  end = str + len - 1;

  /* count and skip leading trim characters.
   * UTF-8 safety: bytes >= 0x80 are part of multi-byte sequences
   * and must not be trimmed individually. */
  while ( lead < len
          && !(is_utf8 && (unsigned char) str[lead] >= 0x80)
          && SHOULD_TRIM( (unsigned char) str[lead], trim_set ) )
    ++lead;

  /* count trailing trim characters (don't go past the leading trim point).
   * UTF-8 safety: same guard — stop if we hit a multi-byte byte. */
  while ( end > (str + lead)
          && !(is_utf8 && (unsigned char) *end >= 0x80)
          && SHOULD_TRIM( (unsigned char) *end, trim_set ) ) {
    --end;
    ++trail;
  }

  if ( lead == 0 && trail == 0 )
    return 0;

  /* trim trailing first (just shorten the string) */
  if ( trail ) {
    SvCUR_set(sv, len - trail);
    SvPVX(sv)[len - trail] = '\0';
  }

  /* trim leading via sv_chop (adjusts PVX pointer + OOK offset) */
  if ( lead )
    sv_chop(sv, SvPVX(sv) + lead);

  SvSETMAGIC(sv);
  return (IV)(lead + trail);
}


/*
 * _apply_fast_map: apply a precomputed 256-byte lookup table to produce
 * a new SV.  Shared by both the inline fast path and the compiled-map path.
 */
static SV *_apply_fast_map(pTHX_ const char *src, STRLEN len,
                           const char *fast_map, int is_utf8, SV *orig) {
  SV *reply;
  char *str;
  STRLEN i;
  STRLEN out_len = len;

  reply = newSV( len + 1 );
  SvPOK_on(reply);
  str = SvPVX(reply);

  if ( !is_utf8 ) {
    for ( i = 0; i < len; ++i )
      str[i] = fast_map[(unsigned char) src[i]];
  } else if ( has_high_byte(fast_map, 0x80) ) {
    /* an ASCII byte mapped to a byte >= 0x80 becomes two UTF-8 bytes */
    if ( len > ((STRLEN)-1 - 1) / 2 )
      croak_memory_wrap();
    SvGROW(reply, 2 * len + 1);
    str = SvPVX(reply);
    out_len = 0;
    for ( i = 0; i < len; ++i ) {
      unsigned char c = (unsigned char) src[i];
      if ( c >= 0x80 ) {
        STRLEN k, seq_len = UTF8_SEQ_LEN(c);
        if ( i + seq_len > len ) seq_len = len - i;
        for ( k = 0; k < seq_len; ++k )
          str[out_len++] = src[i + k];
        i += seq_len - 1;
      } else {
        unsigned char b = (unsigned char) fast_map[c];
        if ( b >= 0x80 ) {
          str[out_len++] = (char) (0xC0 | (b >> 6));
          str[out_len++] = (char) (0x80 | (b & 0x3F));
        } else {
          str[out_len++] = (char) b;
        }
      }
    }
  } else {
    /* 1:1 map preserves length — copy first, then patch ASCII bytes only */
    memcpy(str, src, len);
    for ( i = 0; i < len; ++i ) {
      unsigned char c = (unsigned char) str[i];
      if ( c >= 0x80 ) {
        STRLEN seq_len = UTF8_SEQ_LEN(c);
        if ( i + seq_len > len ) seq_len = len - i;
        i += seq_len - 1;
      } else {
        str[i] = fast_map[c];
      }
    }
  }
  str[out_len] = '\0';
  SvCUR_set(reply, out_len);

  if ( SvUTF8(orig) )
    SvUTF8_on(reply);
  PROPAGATE_TAINT(orig, reply);
  return reply;
}

/*
 * _apply_fast_map_inplace: apply a precomputed 256-byte lookup table
 * in-place.  Returns the number of bytes changed.
 */
static IV _apply_fast_map_inplace(pTHX_ const char *fast_map, char *str,
                                  STRLEN len, int is_utf8) {
  STRLEN i;
  IV count = 0;

  /* a byte >= 0x80 cannot be written in place into a UTF-8 string:
   * croak before changing anything if an ASCII byte maps to one */
  if ( is_utf8 && has_high_byte(fast_map, 0x80) ) {
    for ( i = 0; i < len; ++i ) {
      unsigned char c = (unsigned char) str[i];
      if ( c >= 0x80 ) {
        STRLEN seq_len = UTF8_SEQ_LEN(c);
        if ( i + seq_len > len ) seq_len = len - i;
        i += seq_len - 1;
      } else if ( (unsigned char) fast_map[c] >= 0x80 )
        croak("replace_inplace: map writes a byte >= 0x80 into a UTF-8 string"
              " (use replace() instead)");
    }
  }

  if ( !is_utf8 ) {
    for ( i = 0; i < len; ++i ) {
      char replacement = fast_map[(unsigned char) str[i]];
      if ( str[i] != replacement ) {
        str[i] = replacement;
        ++count;
      }
    }
  } else {
    for ( i = 0; i < len; ++i ) {
      unsigned char c = (unsigned char) str[i];
      if ( c >= 0x80 ) {
        STRLEN seq_len = UTF8_SEQ_LEN(c);
        if ( i + seq_len > len ) seq_len = len - i;
        i += seq_len - 1;
        continue;
      }
      {
        char replacement = fast_map[c];
        if ( str[i] != replacement ) {
          str[i] = replacement;
          ++count;
        }
      }
    }
  }
  return count;
}

/*
 * _private_copy: return a mortal copy of n bytes at ptr, for reading input
 * that Perl code (a callback, a FETCH) may change or free.
 */
static char *_private_copy(pTHX_ const char *ptr, STRLEN n) {
  return SvPVX( sv_2mortal( newSVpvn( ptr, n ) ) );
}

/* PUT_SLOW: run a put_* helper in _replace_str, then reload the buffer locals */
#define PUT_SLOW(call) \
  do { ix_newstr = (call); str = SvPVX(reply); str_size = SvLEN(reply); \
       out_utf8 = SvUTF8(reply) ? 1 : 0; } while (0)

SV *_replace_str( pTHX_ SV *sv, SV *map ) {
  STRLEN len;
  char *src;
  STRLEN        i = 0;
  char     *ptr;
  char           *str;                      /* pointer into reply SV's buffer */
  STRLEN      str_size;                     /* start with input length + some padding */
  STRLEN   ix_newstr = 0;
  AV           *mapav;
  SV           *reply;
  SV          **ary;                        /* map array elements (C89: declared at top) */
  SSize_t       map_top;                    /* highest valid index in the map */
  int           is_utf8;                    /* whether the input string is UTF-8 */
  int           is_tainted;                 /* whether the input string is tainted */
  int           own_src = 0;                /* ptr reads from a private copy */
  int           out_utf8;                   /* whether the output is UTF-8 */

  /* Compiled map: precomputed 256-byte lookup table — skip _build_fast_map */
  {
    char compiled_buf[COMPILED_MAP_SIZE];
    char *compiled = _is_compiled_map(aTHX_ map, compiled_buf);
    if ( compiled ) {
      src = SvPV_nomg(sv, len);
      is_utf8 = SvUTF8(sv) ? 1 : 0;
      return _apply_fast_map(aTHX_ src, len, compiled, is_utf8, sv);
    }
  }

  mapav = _map_av(aTHX_ map);
  if ( !mapav || AvFILLp(mapav) < 0 ) {
      src = SvPV_nomg(sv, len);
      reply = newSVpvn_flags( src, len, SvUTF8(sv) );
      PROPAGATE_TAINT(sv, reply);
      return reply;
  }

  src = SvPV_nomg(sv, len);
  ptr = src;
  str_size = len + 64;

  ary = AvARRAY(mapav);
  map_top = AvFILLp(mapav);
  is_utf8 = SvUTF8(sv) ? 1 : 0;
  is_tainted = SvTAINTED(sv) ? 1 : 0;
  out_utf8 = is_utf8;

  /*
   * Fast path: when every map entry is a 1:1 byte replacement (single-char
   * PV, IV 0-255, or identity), we precompute a 256-byte lookup table and
   * avoid per-byte SV type dispatch entirely.
   */
  {
    char fast_map[256];

    if ( _build_fast_map( aTHX_ fast_map, ary, map_top ) )
      return _apply_fast_map(aTHX_ src, len, fast_map, is_utf8, sv);
  }
  /* end fast path — fall through to general path */

  /*
   * Allocate the reply SV up front and write directly into its buffer.
   * This avoids Newx + newSVpvn_flags + Safefree (one alloc + copy saved).
   * Mortal, so a croak from Perl code (callback, FETCH, overload) frees it.
   */
  reply = sv_2mortal( newSV( str_size ) );
  SvPOK_on(reply);
  str = SvPVX(reply);
  str_size = SvLEN(reply);
  if ( out_utf8 )
    SvUTF8_on(reply);

  /* callbacks may drop the caller's last reference to the map */
  sv_2mortal( SvREFCNT_inc_simple_NN( (SV *)mapav ) );

  for ( i = 0; i < len; ++i, ++ptr, ++ix_newstr ) {
    unsigned char c;
    int  ix;

    c = (unsigned char) *ptr;

    /* fast lane: a plain string entry, or an integer entry for one byte */
    if ( (SSize_t) c <= map_top && ary[c] && !( is_utf8 && c >= 0x80 ) ) {
      SV *e = ary[c];
      U32 fl = SvFLAGS(e);
      if ( ( fl & (SVf_POK | SVs_GMG) ) == SVf_POK ) {
        STRLEN slen = SvCUR(e);
        const char *rp = SvPVX(e);
        int e_utf8 = SvUTF8(e) ? 1 : 0;
        if ( slen == 0 ) {
          --ix_newstr;
          continue;
        }
        if ( e_utf8 == out_utf8 || ( e_utf8 && !has_high_byte(rp, slen) ) ) {
          STRLEN k;
          if ( UNLIKELY( str_size <= ix_newstr + slen ) ) {
            STRLEN size = str_size;
            str = ensure_buffer_space(aTHX_ reply, &size, ix_newstr + slen);
            str_size = SvLEN(reply);
          }
          for ( k = 0; k < slen; ++k )
            str[ix_newstr + k] = rp[k];
          ix_newstr += slen - 1;
          continue;
        }
        if ( !e_utf8 && slen <= ((STRLEN)-1) / 4 ) {
          /* byte entry into a UTF-8 output: bytes >= 0x80 become two bytes */
          STRLEN k;
          if ( UNLIKELY( str_size <= ix_newstr + 2 * slen ) ) {
            STRLEN size = str_size;
            str = ensure_buffer_space(aTHX_ reply, &size, ix_newstr + 2 * slen);
            str_size = SvLEN(reply);
          }
          for ( k = 0; k < slen; ++k ) {
            unsigned char b = (unsigned char) rp[k];
            if ( b >= 0x80 ) {
              str[ix_newstr++] = (char) (0xC0 | (b >> 6));
              str[ix_newstr++] = (char) (0x80 | (b & 0x3F));
            } else {
              str[ix_newstr++] = (char) b;
            }
          }
          --ix_newstr;
          continue;
        }
      } else if ( ( fl & (SVf_IOK | SVf_POK | SVs_GMG | SVf_IVisUV | SVf_ROK) ) == SVf_IOK ) {
        IV val = SvIVX(e);
        if ( val >= 0 && ( val < 0x80 || ( val <= 0xFF && !out_utf8 ) ) ) {
          if ( UNLIKELY( str_size <= ix_newstr + 1 ) ) {
            STRLEN size = str_size;
            str = ensure_buffer_space(aTHX_ reply, &size, ix_newstr + 1);
            str_size = SvLEN(reply);
          }
          str[ix_newstr] = (char) val;
          continue;
        }
      }
    } else {
      /* copy the run of bytes the map leaves alone, within the buffer's room */
      const char *p = ptr;
      char *d = str + ix_newstr;
      STRLEN n = len - i, room = str_size - ix_newstr - 1, done;
      SV **a = ary;
      SSize_t top = map_top;
      int high = is_utf8 | out_utf8;
      if ( n > room ) n = room;
      for ( ; n; --n, ++p ) {
        unsigned char b = (unsigned char) *p;
        if ( (b >= 0x80 && high) || ( (SSize_t) b <= top && a[b] ) )
          break;
        *d++ = (char) b;
      }
      done = (STRLEN) (p - ptr);
      i += done;
      ptr += done;
      ix_newstr += done;
      if ( i >= len )
        break;
    }
    c = (unsigned char) *ptr;
    ix = (int) c;

    /* room for the byte written at ix_newstr plus the trailing NUL */
    if ( str_size <= ix_newstr + 1 ) {
      STRLEN size = str_size;
      str = ensure_buffer_space(aTHX_ reply, &size, ix_newstr + 1);
      str_size = SvLEN(reply);
    }

    /*
     * UTF-8 safety: when the input has the UTF-8 flag set,
     * multi-byte sequences (bytes >= 0x80) must be copied through
     * unchanged. We only apply the replacement map to ASCII bytes
     * (0x00–0x7F). This prevents corrupting multi-byte characters
     * whose continuation bytes might collide with map entries.
     */
    if ( is_utf8 && c >= 0x80 ) {
      STRLEN seq_len = UTF8_SEQ_LEN(c);

      /* clamp to remaining bytes to avoid overread on malformed input */
      if ( i + seq_len > len ) seq_len = len - i;

      /* copy the entire multi-byte sequence */
      if ( str_size <= ix_newstr + seq_len ) {
        STRLEN size = str_size;
        str = ensure_buffer_space(aTHX_ reply, &size, ix_newstr + seq_len);
        str_size = SvLEN(reply);
      }
      Copy(ptr, str + ix_newstr, seq_len, char);
      ix_newstr += seq_len - 1;
      i += seq_len - 1;
      ptr += seq_len - 1;
      continue;
    }

    /* default: the original byte (a character once the output is UTF-8) */
    if ( ix > map_top
      || !ary[ix]
      ) {
      if ( c < 0x80 || !out_utf8 )
        str[ix_newstr] = (char) c;
      else
        PUT_SLOW( put_bytes(aTHX_ reply, ix_newstr, ptr, 1, 1) );
      continue;
    } else {
      SV *entry = ary[ix];
      int scoped = 0;

      /* tied/magical entry: FETCH may change the input or the map */
      if ( SvGMAGICAL( entry ) ) {
        if ( !own_src ) {
          ptr = _private_copy(aTHX_ ptr, len - i);
          own_src = 1;
        }
        ENTER;
        SAVETMPS;
        scoped = 1;
        /* hold the entry: its FETCH may free it (Perl < 5.18 does not) */
        entry = sv_mortalcopy( sv_2mortal( SvREFCNT_inc_simple_NN( entry ) ) );
        /* before Perl 5.18 a copy of a magical value carries only private flags */
        if ( SvPOKp(entry) && !SvPOK(entry) ) SvPOK_on(entry);
        if ( SvIOKp(entry) && !SvIOK(entry) ) SvIOK_on(entry);
        if ( SvNOKp(entry) && !SvNOK(entry) ) SvNOK_on(entry);
        ary = AvARRAY(mapav);
        map_top = AvFILLp(mapav);
      }

      if ( SvPOK( entry ) ) {
        STRLEN slen;
        char *replace = SvPV( entry, slen ); /* length of the string used for replacement */
        if ( slen == 0  ) {
          --ix_newstr;
        } else {
          int s_utf8 = SvUTF8(entry) ? 1 : 0;
          if ( s_utf8 == out_utf8 || !has_high_byte(replace, slen) ) {
            /* same encoding, or ASCII: plain copy */
            if ( str_size <= ix_newstr + slen ) {
              STRLEN size = str_size;
              str = ensure_buffer_space(aTHX_ reply, &size, ix_newstr + slen);
              str_size = SvLEN(reply);
            }
            {
              STRLEN k;
              for ( k = 0; k < slen; ++k )
                str[ix_newstr + k] = replace[k];
            }
            ix_newstr += slen - 1;
          } else {
            PUT_SLOW( put_pv(aTHX_ reply, ix_newstr, replace, slen, s_utf8) );
          }
        }
      } else if ( SvIOK( entry ) || SvNOK( entry ) ) {
        /* IV/NV support: treat the integer value as an ordinal (chr) */
        IV val = SvIV( entry );
        char b = ( val >= 0 && val <= 255 ) ? (char) val : (char) c;
        /* out-of-range values: keep original character */
        if ( (unsigned char) b < 0x80 || !out_utf8 )
          str[ix_newstr] = b;
        else
          PUT_SLOW( put_bytes(aTHX_ reply, ix_newstr, &b, 1, 1) );
      } else if ( IS_CODEREF( entry ) ) {
        /* Code ref: call the sub with the character as argument */
        dSP;
        SV *arg;
        SV *result;
        I32 count;
        char ch_buf[2];

        /* the callback may change or free the input: read the rest from a copy */
        if ( !own_src ) {
          ptr = _private_copy(aTHX_ ptr, len - i);
          own_src = 1;
        }

        ch_buf[0] = (char) c;
        ch_buf[1] = '\0';
        arg = newSVpvn( ch_buf, 1 );
        if ( is_utf8 )
          SvUTF8_on( arg );
        /* Propagate taint from source to callback argument */
        if ( is_tainted )
          SvTAINTED_on( arg );
        sv_2mortal( arg );

        ENTER;
        SAVETMPS;

        PUSHMARK(SP);
        XPUSHs( arg );
        PUTBACK;

        count = call_sv( SvRV( entry ), G_SCALAR | G_EVAL );

        SPAGAIN;

        if ( SvTRUE( ERRSV ) ) {
          /* Callback died: re-throw so the caller sees the original error. */
          (void) POPs;
          PUTBACK;
          FREETMPS;
          LEAVE;
          croak_sv( ERRSV );
        }

        result = count == 1 ? POPs : &PL_sv_undef;
        if ( SvOK( result ) ) {
          STRLEN slen;
          char *replace = SvPV( result, slen );
          /* SvPV guaranteed non-NULL for valid SV; SvOK check above ensures valid SV */

          if ( slen == 0 ) {
            --ix_newstr;
          } else {
            PUT_SLOW( put_pv(aTHX_ reply, ix_newstr, replace, slen,
                             SvUTF8(result) ? 1 : 0) );
          }
        } else {
          /* undef result: keep original */
          PUT_SLOW( put_bytes(aTHX_ reply, ix_newstr, ptr, 1, out_utf8) );
        }

        PUTBACK;
        FREETMPS;
        LEAVE;

        /* the callback may have resized or emptied the map */
        ary = AvARRAY(mapav);
        map_top = AvFILLp(mapav);
      } else {
        /* undef or other entry: keep original */
        PUT_SLOW( put_bytes(aTHX_ reply, ix_newstr, ptr, 1, out_utf8) );
      } /* end - SvPOK / SvIOK / SvNOK / code ref */

      if ( scoped ) {
        FREETMPS;
        LEAVE;
      }
    } /* end - map_top || AvARRAY */
  }

  str[ix_newstr] = '\0';
  SvCUR_set(reply, ix_newstr);
  if ( out_utf8 )
    SvUTF8_on(reply);
  if ( is_tainted )
    SvTAINTED_on(reply);

  return SvREFCNT_inc_simple_NN(reply);
}

/*
 * _replace_inplace: modify the SV's string buffer directly.
 *
 * Only supports 1:1 byte replacements: each map entry must be either
 * undef (keep original), a single-character PV, or an IV/NV in 0-255.
 * Entries that would expand or delete characters cause a croak.
 *
 * Returns the number of bytes actually changed.
 * UTF-8 safe: multi-byte sequences (>= 0x80) are skipped.
 */
IV _replace_inplace( pTHX_ SV *sv, SV *map ) {
  STRLEN len;
  char *str;
  STRLEN i;
  AV *mapav;
  SV **ary;
  SSize_t map_top;
  int is_utf8;
  IV count = 0;

  /* Compiled map: precomputed 256-byte lookup table */
  {
    char compiled_buf[COMPILED_MAP_SIZE];
    char *compiled = _is_compiled_map(aTHX_ map, compiled_buf);
    if ( compiled ) {
      SvPV_force_nomg_nolen(sv);
      str = SvPVX(sv);
      len = SvCUR(sv);
      is_utf8 = SvUTF8(sv) ? 1 : 0;
      count = _apply_fast_map_inplace(aTHX_ compiled, str, len, is_utf8);
      if ( count )
        SvSETMAGIC(sv);
      return count;
    }
  }

  mapav = _map_av(aTHX_ map);
  if ( !mapav || AvFILLp(mapav) < 0 ) {
      return 0; /* no valid map, nothing to do */
  }

  /* make the SV writable (COW handling) */
  SvPV_force_nomg_nolen(sv);
  str = SvPVX(sv);
  len = SvCUR(sv);

  ary = AvARRAY(mapav);
  map_top = AvFILLp(mapav);
  is_utf8 = SvUTF8(sv) ? 1 : 0;

  /*
   * Fast path: precompute a 256-byte lookup table.
   * Only valid when all map entries are 1:1 byte replacements.
   * Croaks on multi-char/empty entries are deferred to the general path.
   */
  {
    char fast_map[256];

    if ( _build_fast_map( aTHX_ fast_map, ary, map_top ) ) {
      count = _apply_fast_map_inplace(aTHX_ fast_map, str, len, is_utf8);
      if ( count )
        SvSETMAGIC(sv);
      return count;
    }
  }
  /* end fast path */

  for ( i = 0; i < len; ++i ) {
    unsigned char c = (unsigned char) str[i];
    int ix = (int) c;

    /* UTF-8 safety: skip multi-byte sequences */
    if ( is_utf8 && c >= 0x80 ) {
      STRLEN seq_len = UTF8_SEQ_LEN(c);
      if ( i + seq_len > len ) seq_len = len - i;
      i += seq_len - 1; /* -1 because the loop increments */
      continue;
    }

    if ( ix > map_top || !ary[ix] )
      continue;

    {
      SV *entry = ary[ix];
      if ( SvGMAGICAL( entry ) ) {
        croak("replace_inplace: map entry for byte %d is tied or magical"
              " (not supported for in-place replacement; use replace() instead)", ix);
      }
      if ( SvPOK( entry ) ) {
        STRLEN slen;
        char *replace = SvPV( entry, slen );
        if ( slen == 1 ) {
          if ( is_utf8 && (unsigned char) replace[0] >= 0x80 )
            croak("replace_inplace: map writes a byte >= 0x80 into a UTF-8 string"
                  " (use replace() instead)");
          if ( str[i] != replace[0] ) {
            str[i] = replace[0];
            ++count;
          }
        } else {
          croak("replace_inplace: map entry for byte %d is a %"UVuf"-char string"
                " (only single-char replacements allowed)", ix, (UV)slen);
        }
      } else if ( SvIOK( entry ) || SvNOK( entry ) ) {
        IV val = SvIV( entry );
        if ( val >= 0 && val <= 255 ) {
          if ( is_utf8 && val >= 0x80 )
            croak("replace_inplace: map writes a byte >= 0x80 into a UTF-8 string"
                  " (use replace() instead)");
          if ( str[i] != (char) val ) {
            str[i] = (char) val;
            ++count;
          }
        }
        /* out-of-range: keep original */
      } else if ( IS_CODEREF( entry ) ) {
        croak("replace_inplace: map entry for byte %d is a code ref"
              " (not supported for in-place replacement; use replace() instead)", ix);
      }
    }
  }

  if ( count )
    SvSETMAGIC(sv);
  return count;
}

/*
 * _compile_map: precompute a 256-byte fast lookup table from a map arrayref.
 *
 * Returns a blessed reference to a PV SV containing the 256-byte table.
 * Croaks if the map contains entries not eligible for fast-path (coderefs,
 * multi-char strings, empty strings / deletion).
 *
 * Using a compiled map with replace() or replace_inplace() avoids rebuilding
 * the lookup table on every call — significant win in tight loops.
 */
SV *_compile_map( pTHX_ SV *map ) {
  AV *mapav;
  SV **ary;
  SSize_t map_top;
  char fast_map[256];
  SV *obj;
  SV *ref;

  mapav = _map_av(aTHX_ map);
  if ( !mapav )
    croak("compile_map: argument must be an array reference");

  if ( AvFILLp(mapav) < 0 )
    croak("compile_map: empty map");

  ary = AvARRAY(mapav);
  map_top = AvFILLp(mapav);

  if ( !_build_fast_map( aTHX_ fast_map, ary, map_top ) )
    croak("compile_map: map contains entries not eligible for compilation"
          " (coderefs, multi-char strings, empty strings, or tied entries)");

  obj = newSVpvn(fast_map, COMPILED_MAP_SIZE);
  ref = newRV_noinc(obj);
  sv_bless(ref, gv_stashpvn(COMPILED_MAP_CLASS,
           sizeof(COMPILED_MAP_CLASS) - 1, GV_ADD));
  return ref;
}

MODULE = Char__Replace       PACKAGE = Char::Replace

PROTOTYPES: DISABLE

SV*
compile_map(map)
  SV *map;
CODE:
  RETVAL = _compile_map( aTHX_ map );
OUTPUT:
  RETVAL

SV*
replace(sv, map)
  SV *sv;
  SV *map;
CODE:
  HOLD_ARG(sv);
  HOLD_ARG(map);
  SvGETMAGIC(sv);
  if ( sv && SvOK(sv) && !SvROK(sv) ) {
     RETVAL = _replace_str( aTHX_ sv, map );
  } else {
     RETVAL = &PL_sv_undef;
  }
OUTPUT:
  RETVAL

SV*
trim(sv, ...)
  SV *sv;
CODE:
  HOLD_ARG(sv);
  if ( items >= 2 )
    HOLD_ARG(ST(1));
  SvGETMAGIC(sv);
  /* $chars FETCH may change the input: run it before testing the input */
  if ( items >= 2 )
    SvGETMAGIC(ST(1));
  if ( sv && SvOK(sv) && !SvROK(sv) ) {
     const char *trim_set = NULL;
     char trim_buf[256];
     if ( items >= 2 && SvOK(ST(1)) && !SvROK(ST(1)) ) {
       STRLEN chars_len;
       const char *chars = SvPV_nomg(ST(1), chars_len);
       _build_trim_set(chars, chars_len, trim_buf);
       trim_set = trim_buf;
     }
     RETVAL = _trim_sv( aTHX_ sv, trim_set );
  } else {
     RETVAL = &PL_sv_undef;
  }
OUTPUT:
  RETVAL

IV
replace_inplace(sv, map)
  SV *sv;
  SV *map;
CODE:
  HOLD_ARG(sv);
  HOLD_ARG(map);
  SvGETMAGIC(sv);
  if ( sv && SvOK(sv) && !SvROK(sv) ) {
     RETVAL = _replace_inplace( aTHX_ sv, map );
  } else {
     RETVAL = 0;
  }
OUTPUT:
  RETVAL

IV
trim_inplace(sv, ...)
  SV *sv;
CODE:
  HOLD_ARG(sv);
  if ( items >= 2 )
    HOLD_ARG(ST(1));
  SvGETMAGIC(sv);
  /* $chars FETCH may change the input: run it before testing the input */
  if ( items >= 2 )
    SvGETMAGIC(ST(1));
  if ( sv && SvOK(sv) && !SvROK(sv) ) {
     const char *trim_set = NULL;
     char trim_buf[256];
     if ( items >= 2 && SvOK(ST(1)) && !SvROK(ST(1)) ) {
       STRLEN chars_len;
       const char *chars = SvPV_nomg(ST(1), chars_len);
       _build_trim_set(chars, chars_len, trim_buf);
       trim_set = trim_buf;
     }
     RETVAL = _trim_inplace( aTHX_ sv, trim_set );
  } else {
     RETVAL = 0;
  }
OUTPUT:
  RETVAL

void
trim_list(strings_ref, ...)
  SV *strings_ref;
PPCODE:
{
  AV *strings;
  SSize_t i, num_strings;
  const char *trim_set = NULL;
  char trim_buf[256];

  if ( !strings_ref || !SvROK(strings_ref)
       || SvTYPE(SvRV(strings_ref)) != SVt_PVAV )
    croak("trim_list: first argument must be an array reference");

  /* a FETCH ($chars or an element) may drop the caller's last reference */
  strings = (AV *)SvRV(strings_ref);
  HOLD_ARG( (SV *)strings );

  /* Build trim set once from optional $chars argument */
  if ( items >= 2 )
    SvGETMAGIC(ST(1));
  if ( items >= 2 && SvOK(ST(1)) && !SvROK(ST(1)) ) {
    STRLEN chars_len;
    const char *chars = SvPV_nomg(ST(1), chars_len);
    _build_trim_set(chars, chars_len, trim_buf);
    trim_set = trim_buf;
  }

  num_strings = av_len(strings) + 1;

  EXTEND(SP, num_strings);

  for ( i = 0; i < num_strings; ++i ) {
    SV **svp = av_fetch(strings, i, 0);
    SV *elem = svp ? *svp : NULL;
    SV *result = &PL_sv_undef;

    /* magic or callbacks may run Perl code: keep SP out of their way */
    PUTBACK;
    if ( elem ) {
      /* FETCH may free the element or move AvARRAY */
      sv_2mortal( SvREFCNT_inc_simple_NN( elem ) );
      SvGETMAGIC(elem);
    }
    if ( elem && SvOK(elem) && !SvROK(elem) )
      result = sv_2mortal( _trim_sv( aTHX_ elem, trim_set ) );
    SPAGAIN;
    PUSHs( result );
  }
}

void
replace_inplace_list(strings_ref, map)
  SV *strings_ref;
  SV *map;
PPCODE:
{
  AV *strings;
  SSize_t i, num_strings;
  const char *fast_map_ptr = NULL;
  char fast_map[256];

  if ( !strings_ref || !SvROK(strings_ref)
       || SvTYPE(SvRV(strings_ref)) != SVt_PVAV )
    croak("replace_inplace_list: first argument must be an array reference");

  /* FETCHSIZE or callbacks may drop the caller's last reference to either */
  strings = (AV *)SvRV(strings_ref);
  HOLD_ARG( (SV *)strings );
  HOLD_ARG(map);
  num_strings = av_len(strings) + 1;

  /* Check for compiled map first (precomputed 256-byte lookup) */
  fast_map_ptr = _is_compiled_map(aTHX_ map, fast_map);

  /* Build fast map from array if not already compiled */
  if ( !fast_map_ptr ) {
    AV *mapav = _map_av(aTHX_ map);
    if ( mapav && AvFILLp(mapav) >= 0
         && _build_fast_map( aTHX_ fast_map, AvARRAY(mapav), AvFILLp(mapav) ) )
      fast_map_ptr = fast_map;
  }

  EXTEND(SP, num_strings);

  for ( i = 0; i < num_strings; ++i ) {
    SV **svp = av_fetch(strings, i, 0);
    SV *elem = svp ? *svp : NULL;

    IV count = 0;

    /* magic may run Perl code: keep SP out of its way */
    PUTBACK;
    if ( elem ) {
      /* FETCH may free the element or move AvARRAY */
      sv_2mortal( SvREFCNT_inc_simple_NN( elem ) );
      SvGETMAGIC(elem);
    }
    if ( !elem || !SvOK(elem) || SvROK(elem) ) {
      count = 0;
    } else if ( fast_map_ptr ) {
      /* Fast path: use precomputed lookup table */
      SvPV_force_nomg_nolen(elem);
      count = _apply_fast_map_inplace(aTHX_ fast_map_ptr, SvPVX(elem),
                                      SvCUR(elem),
                                      SvUTF8(elem) ? 1 : 0);
      if ( count )
        SvSETMAGIC(elem);
    } else {
      /* General path: delegate to _replace_inplace per element */
      count = _replace_inplace( aTHX_ elem, map );
    }
    SPAGAIN;
    PUSHs( sv_2mortal( newSViv(count) ) );
  }
}

void
replace_list(strings_ref, map)
  SV *strings_ref;
  SV *map;
PPCODE:
{
  AV *strings;
  SSize_t i, num_strings;
  const char *fast_map_ptr = NULL;
  char fast_map[256];

  if ( !strings_ref || !SvROK(strings_ref)
       || SvTYPE(SvRV(strings_ref)) != SVt_PVAV )
    croak("replace_list: first argument must be an array reference");

  /* FETCHSIZE or callbacks may drop the caller's last reference to either */
  strings = (AV *)SvRV(strings_ref);
  HOLD_ARG( (SV *)strings );
  HOLD_ARG(map);
  num_strings = av_len(strings) + 1;

  /* Check for compiled map first (precomputed 256-byte lookup) */
  fast_map_ptr = _is_compiled_map(aTHX_ map, fast_map);

  /* Build fast map from array if not already compiled */
  if ( !fast_map_ptr ) {
    AV *mapav = _map_av(aTHX_ map);
    if ( mapav && AvFILLp(mapav) >= 0
         && _build_fast_map( aTHX_ fast_map, AvARRAY(mapav), AvFILLp(mapav) ) )
      fast_map_ptr = fast_map;
  }

  EXTEND(SP, num_strings);

  for ( i = 0; i < num_strings; ++i ) {
    SV **svp = av_fetch(strings, i, 0);
    SV *elem = svp ? *svp : NULL;

    SV *result = &PL_sv_undef;

    /* callbacks may run Perl code and grow the stack: keep SP out of their way */
    PUTBACK;
    if ( elem ) {
      /* FETCH may free the element or move AvARRAY */
      sv_2mortal( SvREFCNT_inc_simple_NN( elem ) );
      SvGETMAGIC(elem);
    }
    if ( !elem || !SvOK(elem) || SvROK(elem) ) {
      result = &PL_sv_undef;
    } else if ( fast_map_ptr ) {
      /* Fast path: use precomputed lookup table via shared helper */
      STRLEN len;
      char *src = SvPV_nomg(elem, len);
      int is_utf8 = SvUTF8(elem) ? 1 : 0;
      result = sv_2mortal(
        _apply_fast_map(aTHX_ src, len, fast_map_ptr, is_utf8, elem) );
    } else {
      /* General path: delegate to _replace_str per element */
      result = sv_2mortal( _replace_str( aTHX_ elem, map ) );
    }
    SPAGAIN;
    PUSHs( result );
  }
}
