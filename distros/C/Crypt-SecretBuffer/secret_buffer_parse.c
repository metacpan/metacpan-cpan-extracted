
/* These local parse functions are independent of the SecretBuffer instance,
 * needing only the 'data' pointer to which the parse_state refers.
 * The pos/lim of the parse state must already be checked against the length
 * of the data before calling these.
 */

/* compute number of bytes needed for one character */
static int sizeof_codepoint_encoding(int codepoint, int encoding);
/* parse codepoint from end of parse and decrement ->lim */
static int sb_parse_prev_codepoint(secret_buffer_parse *parse);
/* parse codepoint from start of parse and increment ->pos */
static int sb_parse_next_codepoint(secret_buffer_parse *parse);
/* encode codepoint into buffer range described by 'parse' */
static bool sb_parse_encode_codepoint(secret_buffer_parse_rw *parse, int codepoint);
/* partial implementation of perl's "unpack": integers, 'a' as Spans, and '/' */
static bool sb_parse_unpack(secret_buffer_parse *p, const U8 *fmt, size_t fmt_len, AV *dst, int default_endian, int recursion_lim);

static bool sb_parse_match_charset_bytes(secret_buffer_parse *parse, const secret_buffer_charset *cset, int flags);
static bool sb_parse_match_charset_codepoints(secret_buffer_parse *parse, const secret_buffer_charset *cset, int flags);
static bool sb_parse_match_str_U8(secret_buffer_parse *parse, const U8 *pattern, size_t pattern_len, int flags);
static bool sb_parse_match_str_I32(secret_buffer_parse *parse, const I32 *pattern, size_t pattern_len, int flags);
static void get_encode_wrap_opts(pTHX_ size_t *wrap, const U8 **join, size_t *join_len);

/* Every change to the 'error' of a parse struct goes through one of these, so that
 * 'bytes_needed' always describes the current error.
 *  SB_PARSE_ERROR:     a failure which more data can't fix
 *  SB_PARSE_TRUNCATED: the span ended early; 'need' is the min additional bytes required
 *  SB_PARSE_CLEAR_ERROR: no error
 */
#define SB_PARSE_ERROR(p, msg)           ((p)->error= (msg), (p)->bytes_needed= 0)
#define SB_PARSE_TRUNCATED(p, msg, need) ((p)->error= (msg), (p)->bytes_needed= (size_t)(need))
#define SB_PARSE_CLEAR_ERROR(p)          ((p)->error= NULL,  (p)->bytes_needed= 0)

static bool parse_encoding(pTHX_ SV *sv, int *out) {
   int enc;
   if (looks_like_number(sv)) {
      IV i= SvIV(sv);
      /* ENCODING_I32 is only for internal use */
      if (i < 0 || i > SECRET_BUFFER_ENCODING_MAX || i == SECRET_BUFFER_ENCODING_I32)
         return false;
      enc= (int) i;
   } else {
      STRLEN len;
      const char *str= SvPV(sv, len);
      switch (len) {
      case  3: if (0 == strcmp(str, "HEX"))        { enc= SECRET_BUFFER_ENCODING_HEX;       break; }
      case  4: if (0 == strcmp(str, "UTF8"))       { enc= SECRET_BUFFER_ENCODING_UTF8;      break; }
      case  5: if (0 == strcmp(str, "ASCII"))      { enc= SECRET_BUFFER_ENCODING_ASCII;     break; }
               if (0 == strcmp(str, "UTF-8"))      { enc= SECRET_BUFFER_ENCODING_UTF8;      break; }
      case  6: if (0 == strcmp(str, "BASE64"))     { enc= SECRET_BUFFER_ENCODING_BASE64;    break; }
      case  7: if (0 == strcmp(str, "UTF16LE"))    { enc= SECRET_BUFFER_ENCODING_UTF16LE;   break; }
               if (0 == strcmp(str, "UTF16BE"))    { enc= SECRET_BUFFER_ENCODING_UTF16BE;   break; }
      case  8: if (0 == strcmp(str, "UTF-16LE"))   { enc= SECRET_BUFFER_ENCODING_UTF16LE;   break; }
               if (0 == strcmp(str, "UTF-16BE"))   { enc= SECRET_BUFFER_ENCODING_UTF16BE;   break; }
      case  9: if (0 == strcmp(str, "ISO8859_1"))  { enc= SECRET_BUFFER_ENCODING_ISO8859_1; break; }
      case 10: if (0 == strcmp(str, "ISO-8859-1")) { enc= SECRET_BUFFER_ENCODING_ISO8859_1; break; }
      default:
         return false;
      }
   }
   if (out) *out= enc;
   return true;
}

/* Public API --------------------------------------------------------------*/

/* initialize a parse struct, but only if it is valid span of the buffer */
bool secret_buffer_parse_init(secret_buffer_parse *parse,
   secret_buffer *buf, size_t pos, size_t lim, int encoding
) {
   Zero(parse, 1, secret_buffer_parse);
   // Sanity check this parse state vs. the buffer
   if (lim > buf->len || pos > lim) {
      SB_PARSE_ERROR(parse, pos > lim? "span starts beyond buffer" : "span ends beyond buffer");
      return false;
   }
   parse->pos= ((U8*) buf->data) + pos;
   parse->lim= ((U8*) buf->data) + lim;
   parse->encoding= encoding;
   parse->sbuf= buf;
   return true;
}

/* Initialize a parse struct, either from a Span, or a SecretBuffer, or a plain Scalar
 * (or a ref to one of those, or an object which overloads stringification).
 * Croaks for anything else that perl could stringify, like other references and globs.
 */
bool secret_buffer_parse_init_from_sv(secret_buffer_parse *parse, SV *sv) {
   dTHX;
   secret_buffer *sb;
   secret_buffer_span *span;
   sv= sb_stringlike_sv(aTHX_ sv);
   /* Is the sv a Span object? */
   if ((span= secret_buffer_span_from_magic(sv, 0))) {
      SV **sb_sv= hv_fetchs((HV*)SvRV(sv), "buf", 1);
      sb= secret_buffer_from_magic(*sb_sv, SECRET_BUFFER_MAGIC_OR_DIE);
      return secret_buffer_parse_init(parse, sb, span->pos, span->lim, span->encoding);
   }
   /* Is the sv a SecretBuffer? */
   else if ((sb= secret_buffer_from_magic(sv, 0))) {
      return secret_buffer_parse_init(parse, sb, 0, sb->len, SECRET_BUFFER_ENCODING_ISO8859_1);
   }
   /* It needs to at least be defined */
   else if (SvOK(sv)) {
      STRLEN len;
      char *buf= SvPV(sv, len);
      Zero(parse, 1, secret_buffer_parse);
      parse->pos= (U8*) buf;
      parse->lim= (U8*) buf + len;
      parse->encoding= SvUTF8(sv)? SECRET_BUFFER_ENCODING_UTF8 : SECRET_BUFFER_ENCODING_ISO8859_1;
      return true;
   }
   else {
      Zero(parse, 1, secret_buffer_parse);
      SB_PARSE_ERROR(parse, "Not a Span, SecretBuffer, or defined scalar");
      return false;
   }
}

/* Scan for a pattern which may be a regex or literal string.
 * Regexes are currently limited to a single charclass.
 */
bool secret_buffer_match(secret_buffer_parse *parse, SV *pattern, int flags) {
   dTHX;
   REGEXP *rx= (REGEXP*)SvRX(pattern);
   secret_buffer_parse pat_parse;

   /* Is the pattern a regexp-ref? */
   if (rx) {
      secret_buffer_charset *cset= secret_buffer_charset_from_regexpref(pattern);
      return secret_buffer_match_charset(parse, cset, flags);
   }

   /* load up a parse struct with the pos, lim, and encoding */
   if (!secret_buffer_parse_init_from_sv(&pat_parse, pattern))
      croak("%s", pat_parse.error);

   /* Remove edge case of zero-length pattern (always matches) */
   if (pat_parse.pos >= pat_parse.lim) {
      if ((flags & SECRET_BUFFER_MATCH_REVERSE))
         parse->pos= parse->lim;
      else
         parse->lim= parse->pos;
      return !(flags & SECRET_BUFFER_MATCH_NEGATE);
   }
   /* Remove edge case of zero-length subject (never matches) */
   if (parse->pos >= parse->lim) {
      return !!(flags & SECRET_BUFFER_MATCH_NEGATE);
   }

   /* Since unicode iteration of the pattern is a hassle and might happen lots of times,
    * convert it to either plain bytes or array of U32 codepoints.
    */
   if (pat_parse.encoding != SECRET_BUFFER_ENCODING_ISO8859_1) {
      int dst_enc= 
         /* these can be transcoded to bytes */
         (pat_parse.encoding == SECRET_BUFFER_ENCODING_ASCII
          || pat_parse.encoding == SECRET_BUFFER_ENCODING_HEX
          || pat_parse.encoding == SECRET_BUFFER_ENCODING_BASE64)
         ? SECRET_BUFFER_ENCODING_ISO8859_1
         : SECRET_BUFFER_ENCODING_I32;
      SSize_t dst_len= secret_buffer_sizeof_transcode(&pat_parse, dst_enc);
      if (dst_len < 0)
         croak("transcode of pattern failed: %s", pat_parse.error);
      /* No need to transcode SECRET_BUFFER_ENCODING_ASCII, but the above size check
       * verified it is clean 7-bit, which is the whole point of that encoding.
       */
      if (pat_parse.encoding == SECRET_BUFFER_ENCODING_ASCII
         /* Likewise, if SECRET_BUFFER_ENCODING_UTF8's I32 len is exactly 4x the number of
          * original bytes, that means every byte became a character, which means every
          * character could fit in a byte. */
         || (pat_parse.encoding == SECRET_BUFFER_ENCODING_UTF8
            && dst_len == (pat_parse.lim - pat_parse.pos) * 4)
      ) {
         pat_parse.encoding= SECRET_BUFFER_ENCODING_ISO8859_1;
      } else {
         /* create a temporary secret buffer to hold the transcode */
         secret_buffer *tmp= secret_buffer_new(0, NULL);
         secret_buffer_parse pat_orig= pat_parse;
         secret_buffer_set_len(tmp, dst_len);
         if (!secret_buffer_parse_init(&pat_parse, tmp, 0, dst_len, dst_enc))
            croak("transcode of pattern failed: %s", pat_parse.error);
         /* Transcode the pattern */
         if (!secret_buffer_transcode(&pat_orig, (secret_buffer_parse_rw*) &pat_parse))
            croak("transcode of pattern failed: %s", pat_orig.error? pat_orig.error : pat_parse.error);
      }
   }
   /* In some cases it would also be nice to transcode the subject first, but the
    * final state of the parse struct carries information back to the caller and
    * needs to refer to original positions of characters. */

   /* Now dipatch to sb_parse_match_str_X */
   if (pat_parse.encoding == SECRET_BUFFER_ENCODING_ISO8859_1) {
      size_t pat_len= pat_parse.lim - pat_parse.pos;
      return sb_parse_match_str_U8(parse, pat_parse.pos, pat_len, flags);
   } else { /* must be _I32 encoding, from above */
      size_t pat_len= (pat_parse.lim - pat_parse.pos) >> 2;
      return sb_parse_match_str_I32(parse, (I32*) pat_parse.pos, pat_len, flags);
   }
}

/* Scan for a pattern which is a set of characters */
bool secret_buffer_match_charset(secret_buffer_parse *parse, secret_buffer_charset *cset, int flags) {
   if (parse->pos >= parse->lim) // empty range
      return false;

   // byte matching gets to use a more efficient algorithm
   return parse->encoding == SECRET_BUFFER_ENCODING_ISO8859_1
      ? sb_parse_match_charset_bytes(parse, cset, flags)
      : sb_parse_match_charset_codepoints(parse, cset, flags);
}

/* Scan for a pattern which is a literal string of bytes.
 */
bool secret_buffer_match_bytestr(secret_buffer_parse *parse, char *data, size_t datalen, int flags) {
   return sb_parse_match_str_U8(parse, (U8*) data, datalen, flags);
}

/* Count number of bytes required to transcode the source.
 * If the source contains an invalid character for its encoding, or that codepoint
 * can't be encoded as the dst_encoding, this returns -1 and sets src->error
 * and also sets src->pos pointing at the character that could not be converted.
 */
SSize_t secret_buffer_sizeof_transcode(secret_buffer_parse *src, int dst_encoding) {
   dTHX;
   // If the source and destination encodings are both bytes, return the length
   if (dst_encoding == src->encoding && src->encoding == 0)
      return src->lim - src->pos;
   // Else need to iterate characters (to validate) and re-encode them
   else {
      size_t dst_size_needed= 0;
      secret_buffer_parse tmp;
      Zero(&tmp, 1, secret_buffer_parse);
      tmp.pos= src->pos;
      tmp.lim= src->lim;
      tmp.encoding= src->encoding;
      while (tmp.pos < tmp.lim) {
         int cp= sb_parse_next_codepoint(&tmp);
         if (cp < 0) return -1;
         int ch_size= sizeof_codepoint_encoding(cp, dst_encoding);
         if (ch_size < 0) return -1;
         dst_size_needed += ch_size;
      }
      // If dest is base64, need special calculation
      if (dst_encoding == SECRET_BUFFER_ENCODING_BASE64) {
         dst_size_needed= ((dst_size_needed + 2) / 3) * 4;
      }
      if (dst_encoding == SECRET_BUFFER_ENCODING_BASE64
       || dst_encoding == SECRET_BUFFER_ENCODING_HEX
      ) {
         const U8 *join;
         size_t wrap, join_len;
         get_encode_wrap_opts(aTHX_ &wrap, &join, &join_len);
         if (wrap && join_len && dst_size_needed > wrap)
            dst_size_needed += ((dst_size_needed - 1) / wrap) * join_len;
      }
      return dst_size_needed;
   }
}

static const char base64_alphabet[64]=
   "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
   "abcdefghijklmnopqrstuvwxyz"
   "0123456789+/";

/*
perl -E 'my @tbl= (-1)x256;
$tbl[ord]= -ord(A)+ord for A..Z;
$tbl[ord]= 26-ord(a)+ord for a..z;
$tbl[ord]= 52-ord(0)+ord for 0..9;
$tbl[ord "+"]= 62;
$tbl[ord "/"]= 63;
$tbl[ord "="]= 64;
say join ",\n", map join(",", @tbl[$_*16 .. $_*16+15]), 0..0xF'
*/
static const int8_t base64_decode_table[256]= {
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,
   52,53,54,55,56,57,58,59,60,61,-1,-1,-1,64,-1,-1,
   -1,0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,
   15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
   -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
   41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
   -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1
};

static void get_encode_wrap_opts(pTHX_ size_t *wrap, const U8 **join, size_t *join_len) {
   SV *sv;
   static const U8 default_join[] = "\n";
   *wrap= 0;
   *join= (const U8*) NULL;
   *join_len= 0;
   sv= get_sv("Crypt::SecretBuffer::_encode_wrap", 0);
   if (sv && SvOK(sv)) {
      IV wrap_iv= SvIV(sv);
      if (wrap_iv > 0)
         *wrap= (size_t) wrap_iv;
   }
   sv= get_sv("Crypt::SecretBuffer::_encode_wrap_delim", 0);
   if (sv && SvOK(sv))
      *join= (const U8*) SvPVbyte(sv, *join_len);
   else if (*wrap) {
      *join= default_join;
      *join_len= 1;
   }
}

/* Transcode characters from one parse state into another.
 * This works sort of like
 *   $data= decode($src_enc, substr($src, $src_pos, $src_len));
 *   substr($dst, $dst_pos, $dst_lim, encode($dst_enc, $data));
 * processing only a range of the source, and replacing only a range of the dest,
 * adjusting the size of dst as needed.  Both src->pos and dst->pos
 * are updated.
 */
bool secret_buffer_transcode(secret_buffer_parse *src, secret_buffer_parse_rw *dst) {
   dTHX;
   SB_PARSE_CLEAR_ERROR(src);
   SB_PARSE_CLEAR_ERROR(dst);
   // If the source and destination encodings are both bytes, use memcpy
   if (dst->encoding == src->encoding && src->encoding == 0) {
      size_t cnt= dst->lim - dst->pos;
      if (src->lim - src->pos != cnt) {
         SB_PARSE_ERROR(dst, "miscalculated buffer length");
         return false;
      }
      memcpy((U8*)dst->pos, src->pos, cnt);
      dst->pos += cnt;
      src->pos += cnt;
   }
   // Else need to iterate characters and re-encode them
   // base64 encoding doesn't work with sb_parse_encode_codepoint, so it gets
   // special treatment.
   else if (dst->encoding == SECRET_BUFFER_ENCODING_BASE64) {
      const U8 *join;
      size_t wrap, join_len, line_pos= 0;
      get_encode_wrap_opts(aTHX_ &wrap, &join, &join_len);
      // Read 3, write 4
      int accum= 0;
      int shift= 16, cp;
      while (src->pos < src->lim) {
         cp= sb_parse_next_codepoint(src);
         if (cp > 0xFF) {
            SB_PARSE_ERROR(dst, "byte out of range");
            return false;
         }
         if (!shift) {
            U8 *writable;
            if (wrap && line_pos && line_pos + 4 > wrap && join_len) {
               if (dst->pos + join_len > dst->lim) {
                  SB_PARSE_ERROR(dst, "miscalculated buffer length");
                  return false;
               }
               memcpy((U8*)dst->pos, join, join_len);
               dst->pos += join_len;
               line_pos= 0;
            }
            writable= (U8*) dst->pos;
            if (dst->pos + 4 > dst->lim) {
               SB_PARSE_ERROR(dst, "miscalculated buffer length");
               return false;
            }
            dst->pos += 4;
            accum |= cp;
            writable[0] = base64_alphabet[0x3F & (accum >> 18)];
            writable[1] = base64_alphabet[0x3F & (accum >> 12)];
            writable[2] = base64_alphabet[0x3F & (accum >> 6)];
            writable[3] = base64_alphabet[0x3F & accum];
            accum= 0;
            shift= 16;
            line_pos += 4;
         }
         else {
            accum |= (cp << shift);
            shift -= 8;
         }
      }
      if (dst->pos + (shift < 16? 4 : 0) != dst->lim) {
         SB_PARSE_ERROR(dst, "miscalculated buffer length");
         return false;
      }
      // write leftover accumulated bits
      if (shift < 16) {
         U8 *writable;
         if (wrap && line_pos && line_pos + 4 > wrap && join_len) {
            if (dst->pos + join_len > dst->lim) {
               SB_PARSE_ERROR(dst, "miscalculated buffer length");
               return false;
            }
            memcpy((U8*)dst->pos, join, join_len);
            dst->pos += join_len;
            line_pos= 0;
         }
         writable= (U8*) dst->pos;
         if (dst->pos + 4 > dst->lim) {
            SB_PARSE_ERROR(dst, "miscalculated buffer length");
            return false;
         }
         dst->pos += 4;
         writable[0] = base64_alphabet[0x3F & (accum >> 18)];
         writable[1] = base64_alphabet[0x3F & (accum >> 12)];
         writable[2] = shift? '=' : base64_alphabet[0x3F & (accum >> 6)];
         writable[3] = '=';
      }
   }
   else if (dst->encoding == SECRET_BUFFER_ENCODING_HEX) {
      const U8 *join;
      size_t wrap, join_len, line_pos= 0;
      get_encode_wrap_opts(aTHX_ &wrap, &join, &join_len);
      while (src->pos < src->lim) {
         int cp= sb_parse_next_codepoint(src);
         U8 *writable;
         if (cp < 0)
            return false;
         if (cp > 0xFF) {
            SB_PARSE_ERROR(dst, "byte out of range");
            return false;
         }
         if (wrap && line_pos && line_pos + 2 > wrap && join_len) {
            if (dst->pos + join_len > dst->lim) {
               SB_PARSE_ERROR(dst, "miscalculated buffer length");
               return false;
            }
            memcpy((U8*)dst->pos, join, join_len);
            dst->pos += join_len;
            line_pos= 0;
         }
         if (dst->pos + 2 > dst->lim) {
            SB_PARSE_ERROR(dst, "miscalculated buffer length");
            return false;
         }
         writable= (U8*) dst->pos;
         dst->pos += 2;
         writable[0] = "0123456789ABCDEF"[(cp >> 4) & 0xF];
         writable[1] = "0123456789ABCDEF"[cp & 0xF];
         line_pos += 2;
      }
   }
   else {
      while (src->pos < src->lim) {
         int len, cp= sb_parse_next_codepoint(src);
         if (cp < 0)
            return false; // error is already set
         len= sb_parse_encode_codepoint(dst, cp);
         if (len < 0)
            return false; // error is already set
      }
      if (dst->pos != dst->lim) {
         SB_PARSE_ERROR(dst, "miscalculated buffer length");
         return false;
      }
   }
   return true;
}

bool
secret_buffer_copy_to(secret_buffer_parse *src, SV *dst_sv, int encoding, bool append) {
   dTHX;
   secret_buffer_parse_rw dst;
   secret_buffer *dst_sbuf= NULL;
   SSize_t need_bytes;
   bool dst_wide= false;

   Zero(&dst, 1, secret_buffer_parse_rw);
   // Encoding may be -1 to indicate the user didn't specify, in which case we use the
   // same encoding as the source, unless the destination is a perl scalar (handled below)
   dst.encoding= encoding >= 0? encoding : src->encoding;
   if (sv_isobject(dst_sv)) {
      // if object, must be a SecretBuffer
      dst_sbuf= secret_buffer_from_magic(dst_sv, SECRET_BUFFER_MAGIC_OR_DIE);
   }
   else {
      // Going to overwrite the scalar, or if its a scalar-ref, overwrite that.
      if (SvROK(dst_sv) && !sv_isobject(dst_sv) && SvTYPE(SvRV(dst_sv)) <= SVt_PVMG)
         dst_sv= SvRV(dst_sv);
      // Refuse to overwrite any other kind of ref
      if (SvTYPE(dst_sv) > SVt_PVMG || SvROK(dst_sv)) {
         SB_PARSE_ERROR(src, "Can only copy_to scalars or scalar-refs");
         return false;
      }
      // If the source encoding is a type of unicode, and the destination encoding is not
      // specified, then write wide characters (utf-8) to the perl scalar and flag it as utf8
      if (encoding < 0 && SECRET_BUFFER_ENCODING_IS_UNICODE(src->encoding)) {
         dst.encoding= SECRET_BUFFER_ENCODING_UTF8;
         dst_wide= true;
      }
   }
   // Determine how many bytes we need
   need_bytes= secret_buffer_sizeof_transcode(src, dst.encoding);
   if (need_bytes < 0)
      return false;
   // Prepare the buffers for that many bytes
   if (dst_sbuf) {
      // For destination SecretBuffer, set length to 0 unless appending, then
      // ensure enough allocated space for need_bytes, then transcode and update
      // the length in the block below.
      if (!append)
         secret_buffer_set_len(dst_sbuf, 0); /* clears secrets */
      secret_buffer_alloc_at_least(dst_sbuf, dst_sbuf->len + need_bytes);
      dst.pos= (U8*) dst_sbuf->data + dst_sbuf->len;
      dst.lim= dst.pos + need_bytes;
   }
   else {
      // For destination SV, set length to 0 unless appending, then force it to
      // be bytes or utf-8, then grow it to ensure room for additional `need_bytes`.
      U8* ptr;
      STRLEN len;
      // If overwriting, set the length to 0 before forcing to bytes or utf8
      if (!append)
         sv_setpvn(dst_sv, "", 0);
      // force it to the type required
      if (dst_wide) SvPVutf8(dst_sv, len);
      else SvPVbyte(dst_sv, len);
      // grow it to the required length, for writing
      sv_grow(dst_sv, (append? len : 0) + need_bytes + 1);
      ptr= (U8*) SvPVX_mutable(dst_sv) + len;
      // don't forget the NUL terminator
      ptr[need_bytes]= '\0';
      dst.pos= ptr;
      dst.lim= dst.pos + need_bytes;
   }
   if (!secret_buffer_transcode(src, &dst)) {
      if (!src->error) SB_PARSE_ERROR(src, dst.error);
      return false;
   }
   /* update the lengths */
   if (dst_sbuf) {
      dst_sbuf->len += need_bytes;
   }
   else {
      SvCUR_set(dst_sv, SvCUR(dst_sv) + need_bytes);
      SvSETMAGIC(dst_sv);
   }
   return true;
}

/* Append DER length octets (ASN.1 Length field, definite form only).
 *
 * DER rules:
 *  - If len <= 127: single byte [0x00..0x7F]
 *  - Else: first byte is 0x80 | N, where N is # of following length bytes (big-endian),
 *          and the length must be encoded in the minimal number of bytes (no leading 0x00).
 *
 * This function encodes ONLY the length field (not tag/value).
 */
void
secret_buffer_append_uv_asn1_der_length(secret_buffer *buf, UV val) {
   dTHX;
   int enc_len = 1;
   U8 *pos;
   if (val > 127) {
      /* Determine minimal number of bytes needed to represent len in base-256. */
      UV tmp = val;
      while (tmp) {
         enc_len++;
         tmp >>= 8;
      }
   }
   /* In BER/DER, the long-form initial octet has 7 bits of length-of-length.
    * 0x80 is indefinite length (forbidden in DER), 0xFF would mean 127 length bytes.
    * With 64-bit UV enc_len will never exceed 9.
    */
   ASSUME(enc_len < 127);
   secret_buffer_set_len(buf, buf->len + enc_len);
   pos= (U8*) buf->data + buf->len - 1;
   if (val <= 127) {
      *pos = (U8) val;
   } else {
      UV tmp = val;
      /* Write the length big-endian into enc[1..n]. */
      while (tmp) {
         *pos-- = (U8)(tmp & 0xFF);
         tmp >>= 8;
      }
      *pos= (U8) (0x80 | (U8)(enc_len-1));
   }
}

/* Parse ASN.1 DER Length (definite form only) */
bool
secret_buffer_parse_uv_asn1_der_length(secret_buffer_parse *parse, UV *out) {
   /* Work on a local cursor so we can roll back on failure */
   const U8 *pos = parse->pos;
   const U8 *lim = parse->lim;
   UV result;

   if (pos >= lim) {
      SB_PARSE_TRUNCATED(parse, "unexpected end of buffer", 1);
      return false;
   }

   result = *pos++;

   /* If 0..127, the byte is the length value itself, otherwise it is the number of octets
    * to read following that byte. */
   if ((result & 0x80)) {
      int n = result & 0x7F;
      /* 0x80 means indefinite length (BER/CER), forbidden in DER */
      if (n == 0) {
         SB_PARSE_ERROR(parse, "ASN.1 DER indefinite length not allowed");
         return false;
      }
      /* Number of octets should be smallest possible encoding, so if it is larger than size_t
       * don't even bother trying to decode it.
       */
      if (n > sizeof(UV)) {
         SB_PARSE_ERROR(parse, "ASN.1 DER length too large for perl UV");
         return false;
      }
      /* ensure we have that many bytes */
      if ((size_t)(lim - pos) < (size_t)n) {
         SB_PARSE_TRUNCATED(parse, "unexpected end of buffer", n - (lim - pos));
         return false;
      }
      /* DER minimal encoding rules:
       * - no leading 0x00 in the length octets
       * - long form must not be used for lengths <= 127
       */
      lim= pos + n;
      result= *pos++;
      if (!result) {
         SB_PARSE_ERROR(parse, "ASN.1 DER length has leading zero (non-minimal)");
         return false;
      }
      /* Parse remaining bytes of big-endian unsigned integer */
      while (pos < lim)
         result= (result << 8) | *pos++;
      /* DER should not use 1-byte encoding if it would have fit in the initial byte */
      if (result < 0x80) {
         SB_PARSE_ERROR(parse, "ASN.1 DER length should use short form (non-minimal)");
         return false;
      }
   }
   if (out) *out = result;
   parse->pos = pos;
   SB_PARSE_CLEAR_ERROR(parse);
   return true;
}

/* Append canonical unsigned Base128, Little-Endian
 *
 * Rules:
 *  - 7 data bits per byte, little-endian (least significant group first)
 *  - High bit 0x80 set on all bytes except the final byte
 *  - Canonical/minimal: stop as soon as remaining value is 0
 */
void
secret_buffer_append_uv_base128le(secret_buffer *buf, UV val) {
   dTHX;
   U8 *pos;
   int enc_len= 1;
   UV tmp= val >> 7;
   while (tmp) {
      enc_len++;
      tmp >>= 7;
   }
   secret_buffer_set_len(buf, buf->len + enc_len);
   pos= (U8*) buf->data + buf->len - enc_len;
   /* Encode */
   tmp= val;
   do {
      U8 byte = (U8)(tmp & 0x7F);
      tmp >>= 7;
      if (tmp)
         byte |= 0x80;
      *pos++ = byte;
   } while (tmp);
   ASSUME(pos == (U8*)(buf->data + buf->len));
}

/* Parse Unsigned LittleEndian Base128 (also requiring canonical / minimal encoding) */
bool
secret_buffer_parse_uv_base128le(secret_buffer_parse *parse, UV *out) {
   const U8 *pos = parse->pos;
   const U8 *lim = parse->lim;
   UV result= 0, payload;
   int shift= 7;

   if (pos >= lim) {
      SB_PARSE_TRUNCATED(parse, "unexpected end of buffer", 1);
      return false;
   }
   result= payload= *pos & 0x7F;
   /* Scan forward looking for the first byte without the continuation flag */
   while (*pos++ & 0x80) {
      if (pos >= lim) {
         SB_PARSE_TRUNCATED(parse, "unexpected end of buffer", 1);
         return false;
      }
      payload= *pos & 0x7F;
      if (shift > sizeof(UV)*8 - 7) {
         /* Do any of the bits overflow? Is the continuation flag set? */
         if (shift >= sizeof(UV)*8 || (payload >> (sizeof(UV)*8 - shift))) {
            SB_PARSE_ERROR(parse, "Base128-LE value overflows perl UV");
            return false;
         }
      }
      result |= payload << shift;
      shift += 7;
   }
   /* check if the high bits were all zero, meaning an unnecessary byte was encoded */
   if (!payload && result != 0) {
      SB_PARSE_ERROR(parse, "Over-long encoding of Base128-LE");
      return false;
   }
   if (out) *out = result;
   parse->pos = pos;
   SB_PARSE_CLEAR_ERROR(parse);
   return true;
}

/* Append canonical unsigned Base128, Big-Endian
 *
 * Rules:
 *  - 7 data bits per byte, big-endian (most significant group first)
 *  - High bit 0x80 set on all bytes except the final byte
 *  - Canonical/minimal: stop as soon as remaining value is 0
 */
void
secret_buffer_append_uv_base128be(secret_buffer *buf, UV val) {
   dTHX;
   U8 *pos;
   int enc_len= 1, shift;
   UV tmp= val >> 7;
   while (tmp) {
      enc_len++;
      tmp >>= 7;
   }
   secret_buffer_set_len(buf, buf->len + enc_len);
   pos= (U8*) buf->data + buf->len - enc_len;
   /* Encode */
   for (shift= (enc_len-1) * 7; shift >= 0; shift -= 7) {
      U8 byte = (U8)((val >> shift) & 0x7F);
      if (shift)
         byte |= 0x80;
      *pos++ = byte;
   }
   ASSUME(pos == (U8*)(buf->data + buf->len));
}

/* Parse Unsigned BigEndian Base128 (also requiring canonical / minimal encoding) */
bool
secret_buffer_parse_uv_base128be(secret_buffer_parse *parse, UV *out) {
   const U8 *pos = parse->pos;
   const U8 *lim = parse->lim;
   UV result= 0;

   if (pos >= lim) {
      SB_PARSE_TRUNCATED(parse, "unexpected end of buffer", 1);
      return false;
   }
   /* high-bit payload == 0 with continue bit set is an error. */
   if (*pos == 0x80) {
      SB_PARSE_ERROR(parse, "Over-long encoding of Base128-BE");
      return false;
   }
   result= *pos & 0x7F;
   while (*pos++ & 0x80) {
      /* Will existing bits overflow UV when shifted? */
      if (result >> (sizeof(UV)*8 - 7)) {
         SB_PARSE_ERROR(parse, "Base128-BE value overflows perl UV");
         return false;
      }
      if (pos >= lim) {
         SB_PARSE_TRUNCATED(parse, "unexpected end of buffer", 1);
         return false;
      }
      result= (result << 7) | (*pos & 0x7F);
   }
   if (out) *out = result;
   parse->pos = pos;
   SB_PARSE_CLEAR_ERROR(parse);
   return true;
}

/* Private API -------------------------------------------------------------*/

/* Scan raw bytes using only the bitmap */
static bool sb_parse_match_charset_bytes(
   secret_buffer_parse *parse,
   const secret_buffer_charset *cset,
   int flags
) {
   bool negate=   0 != (flags & SECRET_BUFFER_MATCH_NEGATE);
   bool reverse=  0 != (flags & SECRET_BUFFER_MATCH_REVERSE);
   bool multi=    0 != (flags & SECRET_BUFFER_MATCH_MULTI) || cset->match_multi;
   bool anchored= 0 != (flags & SECRET_BUFFER_MATCH_ANCHORED);
   bool consttime=0 != (flags & SECRET_BUFFER_MATCH_CONST_TIME);
   int step= reverse? -1 : 1;
   const U8 *pos= reverse? parse->lim-1 : parse->pos,
            *lim= reverse? parse->pos-1 : parse->lim,
            *span_start= NULL;
   //warn("scan_charset_bytes pos=%p lim=%p len=%d", parse->pos, parse->lim, (int)(parse->lim - parse->pos));

   while (pos != lim) {
      if (sbc_bitmap_test(cset->bitmap, *pos) != negate) {
         // Found.  Now are we looking for a span?
         if (span_start)
            break;
         span_start= pos;
         if (!multi) {
            pos += step;
            break;
         }
         negate= !negate;
      } else if (anchored && !span_start)
         break;
      pos += step;
   }
   /* If constant time operation is requested, we need to perform one sbc_bitmap_test
    * for every character in the span, and make sure the compiler doesn't eliminate it.
    */
   if (consttime) {
      volatile bool sink= false;
      while (pos != lim) {
         sink ^= sbc_bitmap_test(cset->bitmap, *pos);
         pos += step;
      }
      (void) sink;
   }
   // reached end of defined range, and implicitly ends span
   if (reverse) {
      parse->pos= pos + 1;
      parse->lim= span_start? span_start + 1 : parse->pos;
   } else {
      parse->lim= pos;
      parse->pos= span_start? span_start : parse->lim;
   }
   return span_start != NULL;
}

static bool sb_parse_match_charset_codepoints(
   secret_buffer_parse *parse,
   const secret_buffer_charset *cset,
   int flags
) {
   dTHX;
   bool negate=   0 != (flags & SECRET_BUFFER_MATCH_NEGATE);
   bool reverse=  0 != (flags & SECRET_BUFFER_MATCH_REVERSE);
   bool multi=    0 != (flags & SECRET_BUFFER_MATCH_MULTI) || cset->match_multi;
   bool anchored= 0 != (flags & SECRET_BUFFER_MATCH_ANCHORED);
   bool consttime=0 != (flags & SECRET_BUFFER_MATCH_CONST_TIME);
   bool span_started= false;
   bool encoding_error= false;
   const U8 *span_mark= NULL, *prev_mark= reverse? parse->lim : parse->pos;

   while (parse->pos < parse->lim) {
      int codepoint= reverse? sb_parse_prev_codepoint(parse)
                            : sb_parse_next_codepoint(parse);
      // warn("parse.pos=%p  parse.lim=%p  parse.enc=%d  cp=%d  parse.err=%s", parse->pos, parse->lim, parse->encoding, codepoint, parse->error);
      if (codepoint < 0) {// encoding error
         encoding_error= true;
         break;
      }
      if (sbc_test_codepoint(aTHX_ cset, codepoint) != negate) {
         // Found.  Mark boundaries of char.
         // Now are we looking for a span?
         if (span_started)
            break;
         span_started= true;
         span_mark= prev_mark;
         negate= !negate;
         if (!multi) {
            prev_mark= reverse? parse->lim : parse->pos;
            break;
         }
      } else if (anchored && !span_started)
         break;
      prev_mark= reverse? parse->lim : parse->pos;
   }
   /* If constant time operation is requested, we need to perform one sbc_bitmap_test
    * for every character in the span, and make sure the compiler doesn't eliminate it.
    */
   if (consttime) {
      volatile bool sink= false;
      while (parse->pos < parse->lim) {
         int codepoint= reverse? sb_parse_prev_codepoint(parse)
                               : sb_parse_next_codepoint(parse);
         // warn("parse.pos=%p  parse.lim=%p  parse.enc=%d  cp=%d  parse.err=%s", parse->pos, parse->lim, parse->encoding, codepoint, parse->error);
         if (codepoint < 0) { // encoding error
            encoding_error= true;
            sink ^= sbc_test_codepoint(aTHX_ cset, 0);
         }
         else
            sink ^= sbc_test_codepoint(aTHX_ cset, codepoint);
      }
      (void) sink;
   }
   if (encoding_error)
      return false;
   // reached end of defined range
   if (span_started) { // and implicitly ends span
      if (reverse) {
         parse->pos= prev_mark;
         parse->lim= span_mark;
      }
      else {
         parse->pos= span_mark;
         parse->lim= prev_mark;
      }
      return true;
   }
   return false;
}

int sb_parse_codepointcmp(secret_buffer_parse *lhs, secret_buffer_parse *rhs) {
   I32 lhs_cp, rhs_cp;
   volatile int ret= 0;
   /* constant-time iteration per the shorter of the two strings */
   while (lhs->pos < lhs->lim && rhs->pos < rhs->lim) {
      lhs_cp= sb_parse_next_codepoint(lhs);
      if (lhs_cp < 0)
         croak("Encoding error in left-hand buffer");
      rhs_cp= sb_parse_next_codepoint(rhs);
      if (rhs_cp < 0)
         croak("Encoding error in right-hand buffer");
      if (lhs_cp != rhs_cp && !ret)
         ret= lhs_cp < rhs_cp? -1 : 1;
   }
   return ret? ret
        : (lhs->pos < lhs->lim)?  1 /* right string shorter than left */
        : (rhs->pos < rhs->lim)? -1 /* left string shorter than right */
        : 0;
}

/* UTF-8 decoding helper */
static int sb_parse_next_codepoint(secret_buffer_parse *parse) {
   const U8 *pos= parse->pos, *lim= parse->lim;
   int cp, encoding= parse->encoding;
   int need= 0; /* bytes missing from an incomplete character */
   #define SB_RETURN_ERROR(msg) { SB_PARSE_ERROR(parse, msg); return -1; }
   #define SB_RETURN_TRUNCATED(msg, need) { SB_PARSE_TRUNCATED(parse, msg, need); return -1; }

   if (encoding == SECRET_BUFFER_ENCODING_ASCII
    || encoding == SECRET_BUFFER_ENCODING_ISO8859_1
    || encoding == SECRET_BUFFER_ENCODING_UTF8
   ) {
      if (lim - pos < 1)
         SB_RETURN_TRUNCATED("end of span", 1)
      cp= *pos++;
      if (cp >= 0x80 && encoding == SECRET_BUFFER_ENCODING_ASCII)
         SB_RETURN_ERROR("not 7-bit ASCII")
      else if (cp >= 0x80 && encoding == SECRET_BUFFER_ENCODING_UTF8) {
         int min_cp= 0;
         switch ((cp >> 3) & 0xF) {
         case 14:                          // 0b1[1110]yyy
            {  if (lim - pos < 3) { need= 3 - (int)(lim - pos); goto incomplete; }
               min_cp= 0x10000;
               cp &= 0x07;
            }
            if ((*pos & 0xC0) != 0x80) goto invalid;
            cp= (cp << 6) | (*pos++ & 0x3F);
            if (0)
         case 12: case 13:                 // 0b1[110x]yyy
            {  if (lim - pos < 2) { need= 2 - (int)(lim - pos); goto incomplete; }
               min_cp= 0x800;
               cp &= 0x0F;
            }
            if ((*pos & 0xC0) != 0x80) goto invalid;
            cp= (cp << 6) | (*pos++ & 0x3F);
            if (0)
         case 8: case 9: case 10: case 11: // 0b1[10xx]yyy
            {  if (lim - pos < 1) { need= 1 - (int)(lim - pos); goto incomplete; }
               min_cp= 0x80;
               cp &= 0x1F;
            }
            if ((*pos & 0xC0) != 0x80) goto invalid;
            cp= (cp << 6) | (*pos++ & 0x3F);
            break;
         default:
            invalid:    SB_RETURN_ERROR("invalid UTF8 encoding")
            incomplete: SB_RETURN_TRUNCATED("incomplete UTF8 encoding", need)
         }
         if (cp < min_cp)
            SB_RETURN_ERROR("overlong encoding of UTF8 character")
         else if (cp > 0x10FFFF)
            SB_RETURN_ERROR("UTF8 character exceeds max")
      }
      // else all ISO-8859-1 bytes are valid codepoints
   }
   else if (encoding == SECRET_BUFFER_ENCODING_UTF16LE
         || encoding == SECRET_BUFFER_ENCODING_UTF16BE
   ) {
      int low= encoding == SECRET_BUFFER_ENCODING_UTF16LE? 0 : 1;
      if (lim - pos < 2)
         SB_RETURN_TRUNCATED("end of span", 2 - (lim - pos))
      cp= pos[low] | ((int)pos[low^1] << 8);
      pos += 2;
      if (cp >= 0xD800 && cp <= 0xDFFF) {
         if (lim - pos < 2)
            SB_RETURN_TRUNCATED("incomplete UTF16 character", 2 - (lim - pos))
         int w2= pos[low] | ((int)pos[low^1] << 8);
         pos += 2;
         if (w2 < 0xDC00 || w2 > 0xDFFF)
            SB_RETURN_ERROR("invalid UTF16 low surrogate")
         cp = 0x10000 + (((cp & 0x3FF) << 10) | (w2 & 0x3FF));
      }
   }
   else if (encoding == SECRET_BUFFER_ENCODING_HEX) {
      // Skip over whitespace
      while (pos < lim && isspace(*pos))
         pos++;
      if (lim - pos < 2)
         SB_RETURN_TRUNCATED("end of span", 2 - (lim - pos))
      int high= *pos++ - '0';
      int low= *pos++ - '0';
      if (low >= ('a'-'0')) low -= ('a'-'0'-10);
      else if (low >= ('A'-'0')) low -= ('A'-'0'-10);
      if (high >= ('a'-'0')) high -= ('a'-'0'-10);
      else if (high >= ('A'-'0')) high -= ('A'-'0'-10);
      if ((low >> 4) | (high >> 4))
         SB_RETURN_ERROR("not a pair of hex digits")
      cp= (high << 4) | low;
      // skip over whitespace if it takes us to the end of buffer so that caller
      // knows it's EOF before trying another decode.
      while (pos < lim && isspace(*pos))
         pos++;
   }
   else if (encoding == SECRET_BUFFER_ENCODING_BASE64) {
      // Skip over whitespace and control chars
      while (pos < lim && *pos <= ' ')
         pos++;
      // There need to be at least 2 base64 characters left
      if (pos < lim) {
         if (base64_decode_table[*pos] < 0)
            SB_RETURN_ERROR("invalid base64 character");
         // ->pos_bit > 0 means pointer is pointing at a sub-bit of the base64
         // character at *pos (and possible values are 0, 2, or 4)
         cp= (((int)base64_decode_table[*pos++]) << (2 + parse->pos_bit)) & 0xFF;
         while (pos < lim && *pos <= ' ')
            pos++;
      }
      if (pos >= lim) {
         parse->pos_bit= 0;
         SB_RETURN_TRUNCATED("end of span", 1)
      }
      if (base64_decode_table[*pos] < 0)
         SB_RETURN_ERROR("invalid base64 character");
      cp |= base64_decode_table[*pos] >> (4-parse->pos_bit);
      parse->pos_bit += 2;
      // If pos_bit == 6 we've completed a set of 4 b64 chars and fully consumed them.
      if (parse->pos_bit >= 6) {
         pos++;
         parse->pos_bit= 0;
         // consume trailing whitespace
         while (pos < lim && *pos <= ' ')
            pos++;
      }
      else {
         // if next char is '=', terminate the decoding
         const U8 *next= pos+1;
         while (next < lim && *next <= ' ')
            next++;
         if (next < lim && *next == '=') {
            pos= lim; // indicate parsing complete
            parse->pos_bit= 0;
         }
      }
   }
   else if (encoding == SECRET_BUFFER_ENCODING_I32) {
      if (lim - pos < 4)
         SB_RETURN_TRUNCATED("end of span", 4 - (lim - pos));
      cp= *(I32*)pos;
      pos+= 4;
   }
   else SB_RETURN_ERROR("unsupported encoding")
   parse->pos= pos;
   return cp;
   #undef SB_RETURN_ERROR
   #undef SB_RETURN_TRUNCATED
}

static int sb_parse_prev_codepoint(secret_buffer_parse *parse) {
   const U8 *pos= parse->pos, *lim= parse->lim;
   int encoding= parse->encoding;
   int cp;
   #define SB_RETURN_ERROR(msg) { SB_PARSE_ERROR(parse, msg); return -1; }
   #define SB_RETURN_TRUNCATED(msg, need) { SB_PARSE_TRUNCATED(parse, msg, need); return -1; }

   if (encoding == SECRET_BUFFER_ENCODING_ASCII
    || encoding == SECRET_BUFFER_ENCODING_ISO8859_1
    || encoding == SECRET_BUFFER_ENCODING_UTF8
   ) {
      if (lim <= pos)
         SB_RETURN_ERROR("end of span")
      cp= *--lim;
      // handle the simple case first
      if (cp >= 0x80 && encoding != SECRET_BUFFER_ENCODING_ISO8859_1) {
         // Strict ASCII can't encode above 0x7F
         if (encoding == SECRET_BUFFER_ENCODING_ASCII)
            SB_RETURN_ERROR("not 7-bit ASCII")
         // else need to backtrack and then call next_codepoint
         const U8 *start= lim;
         while (start >= pos && (*start & 0xC0) == 0x80)
            --start;
         parse->pos= start;
         cp= sb_parse_next_codepoint(parse);
         if (parse->pos != parse->lim) {// consumed all characters we gave it?
            parse->pos= pos; // restore original pos
            if (cp >= 0) // had a valid char, but extra 0x80 bytes
               SB_PARSE_ERROR(parse, "invalid UTF8 character");
            // else use the error message from next_codepoint
            return -1;
         }
         parse->pos= pos; // restore original pos
         lim= start; // new lim is where we started the parse from
      }
   }
   else if (encoding == SECRET_BUFFER_ENCODING_UTF16LE
         || encoding == SECRET_BUFFER_ENCODING_UTF16BE
   ) {
      if (lim - pos < 2)
         SB_RETURN_ERROR("end of span");
      // handle the simple case first
      lim -= 2;
      int low= (encoding == SECRET_BUFFER_ENCODING_UTF16LE)? 0 : 1;
      cp= lim[low] | ((int)lim[low^1] << 8);
      if (cp >= 0xD800 && cp <= 0xDFFF) {
         if (lim - pos < 4)
            SB_RETURN_ERROR("end of span");
         lim -= 2;
         int w1= lim[low] | ((int)lim[low^1] << 8);
         if (w1 < 0xD800 || w1 > 0xDFFF || cp < 0xDC00)
            SB_RETURN_ERROR("invalid UTF16 surrogate");
         cp = 0x10000 + (((w1 & 0x3FF) << 10) | (cp & 0x3FF));
      }
   }
   else if (encoding == SECRET_BUFFER_ENCODING_HEX) {
      // Skip over whitespace
      while (pos < lim && isspace(lim[-1]))
         lim--;
      if (lim - pos < 2)
         SB_RETURN_ERROR((pos == lim? "end of span" : "incomplete hex pair at end of span"))
      int low= *--lim - '0';
      int high= *--lim - '0';
      if (low >= ('a'-'0')) low -= ('a'-'0'-10);
      else if (low >= ('A'-'0')) low -= ('A'-'0'-10);
      if (high >= ('a'-'0')) high -= ('a'-'0'-10);
      else if (high >= ('A'-'0')) high -= ('A'-'0'-10);
      if ((low >> 4) | (high >> 4))
         SB_RETURN_ERROR("not a pair of hex digits")
      cp= (high << 4) | low;
   }
   else if (encoding == SECRET_BUFFER_ENCODING_BASE64) {
      bool again;
      do {
         again= false;
         // Skip over non-base64 chars
         while (pos < lim && base64_decode_table[lim[-1]] < 0)
            lim--;
         if (pos < lim) {
            //warn("lim-pos=%d, lim[-1]=%c, lim_bit=%d", (int)(lim-pos), lim[-1], parse->lim_bit);
            if (base64_decode_table[lim[-1]] < 0)
               SB_RETURN_ERROR("invalid base64 character");
            // ->lim_bit > 0 means the character lim[-1] is partially consumed.
            // (sequence is 0, 2, 4, 0)
            cp= ((int)base64_decode_table[lim[-1]]) >> parse->lim_bit;
            // parsing an equal sign means 'cp' is bogus and need to go again
            if (lim[-1] == '=')
               again= true;
            --lim;
            // find next base64 char
            while (pos < lim && base64_decode_table[lim[-1]] < 0)
               lim--;
         }
         if (pos >= lim) {
            parse->lim_bit= 0;
            SB_RETURN_ERROR("end of span")
         }
         if (base64_decode_table[lim[-1]] < 0)
            SB_RETURN_ERROR("invalid base64 character");
         //warn(" lim-pos=%d, lim[-1]=%c, lim_bit=%d", (int)(lim-pos), lim[-1], parse->lim_bit);
         cp |= (((int)base64_decode_table[lim[-1]]) << (6 - parse->lim_bit)) & 0xFF;
         parse->lim_bit += 2;
         if (parse->lim_bit >= 6) {
            parse->lim_bit= 0;
            // If completed a set of 4 b64 chars, lim[-1] is consumed, and need to
            // walk backward to find next base64 char
            --lim;
            while (pos < lim && base64_decode_table[lim[-1]] < 0)
               lim--;
         }
         //warn(" cp=%d, lim-pos=%d, lim_bit=%d", cp, (int)(lim-pos), parse->lim_bit);
      } while (again);
   }
   else if (encoding == SECRET_BUFFER_ENCODING_I32) {
      if (lim - pos < 4)
         SB_RETURN_ERROR("end of span");
      lim -= 4;
      cp= *(I32*)lim;
   }
   else SB_RETURN_ERROR("unsupported encoding")
   parse->lim= lim;
   return cp;
   #undef SB_RETURN_ERROR
}

static int sizeof_codepoint_encoding(int codepoint, int encoding) {
   if (encoding == SECRET_BUFFER_ENCODING_ASCII)
      return codepoint < 0x80? 1 : -1;
   if (encoding == SECRET_BUFFER_ENCODING_ISO8859_1)
      return codepoint < 0x100? 1 : -1;
   else if (encoding == SECRET_BUFFER_ENCODING_UTF8)
      return codepoint < 0x80? 1 : codepoint < 0x800? 2 : codepoint < 0x10000? 3 : 4;
   else if (encoding == SECRET_BUFFER_ENCODING_UTF16LE
         || encoding == SECRET_BUFFER_ENCODING_UTF16BE)
      return codepoint >= 0xD800 && codepoint < 0xE000? -1
           : codepoint < 0x10000? 2 : 4;
   else if (encoding == SECRET_BUFFER_ENCODING_HEX)
      return codepoint < 0x100? 2 : -1;
   /* Base64 would need to track an accumulator, so just return 1 and fix it in the caller */
   else if (encoding == SECRET_BUFFER_ENCODING_BASE64)
      return codepoint < 0x100? 1 : -1;
   else if (encoding == SECRET_BUFFER_ENCODING_I32)
      return 4;
   else
      return -1;
}

static bool sb_parse_encode_codepoint(secret_buffer_parse_rw *dst, int codepoint) {
   #define SB_RETURN_ERROR(msg) { SB_PARSE_ERROR(dst, msg); return false; }
   int encoding= dst->encoding, n;
   U8 *dst_pos= dst->pos;
   // codepoints above 0x10FFFF are illegal
   if (codepoint >= 0x110000)
      SB_RETURN_ERROR("invalid codepoint");
   // not quite as efficient as checking during the code below, but saves a bunch of redundancy
   n= sizeof_codepoint_encoding(codepoint, encoding);
   if (n < 0)
      SB_RETURN_ERROR("character too wide for encoding")
   if (dst->lim - dst_pos < n)
      SB_RETURN_ERROR("buffer too small")
   dst->pos += n;

   if (encoding == SECRET_BUFFER_ENCODING_ASCII
    || encoding == SECRET_BUFFER_ENCODING_ISO8859_1
    || encoding == SECRET_BUFFER_ENCODING_UTF8
   ) {
      switch ((n-1)&0x3) { // help the compiler understand there are only 4 possible values
      case 0: *dst_pos++ = (U8) codepoint;
              break;
      case 1: *dst_pos++ = (U8)(0xC0 | (codepoint >> 6));
              *dst_pos++ = (U8)(0x80 | (codepoint & 0x3F));
              break;
      case 2: *dst_pos++ = (U8)(0xE0 | (codepoint >> 12));
              *dst_pos++ = (U8)(0x80 | ((codepoint >> 6) & 0x3F));
              *dst_pos++ = (U8)(0x80 | (codepoint & 0x3F));
              break;
      case 3: *dst_pos++ = (U8)(0xF0 | (codepoint >> 18));
              *dst_pos++ = (U8)(0x80 | ((codepoint >> 12) & 0x3F));
              *dst_pos++ = (U8)(0x80 | ((codepoint >> 6) & 0x3F));
              *dst_pos++ = (U8)(0x80 | (codepoint & 0x3F));
              break;
      }
   }
   else if (encoding == SECRET_BUFFER_ENCODING_UTF16LE
         || encoding == SECRET_BUFFER_ENCODING_UTF16BE
   ) {
      int low= (encoding == SECRET_BUFFER_ENCODING_UTF16LE)? 0 : 1;
      if (n == 2) {
         dst_pos[low] = (U8)(codepoint & 0xFF);
         dst_pos[low^1] = (U8)(codepoint >> 8);
      }
      else {
         int adjusted = codepoint - 0x10000;
         int w0 = 0xD800 | (adjusted >> 10);
         int w1 = 0xDC00 | (adjusted & 0x3FF);
         dst_pos[low]   = (U8)(w0 & 0xFF);
         dst_pos[1^low] = (U8)(w0 >> 8);
         dst_pos[2^low] = (U8)(w1 & 0xFF);
         dst_pos[3^low] = (U8)(w1 >> 8);
      }
   }
   else if (encoding == SECRET_BUFFER_ENCODING_HEX) {
      dst_pos[0] = "0123456789ABCDEF"[(codepoint >> 4) & 0xF];
      dst_pos[1] = "0123456789ABCDEF"[codepoint & 0xF];
   }
   else if (encoding == SECRET_BUFFER_ENCODING_I32) {
      *(I32*)dst_pos = codepoint;
   }
   /* BASE64 is not handled here because the '=' padding can only be generated in
    * a context that knows when we are ending on a non-multiple-of-4. */
   else SB_RETURN_ERROR("unsupported encoding");
   return true;
   #undef SB_RETURN_ERROR
}

#define SB_PARSE_MATCH_STR_FN sb_parse_match_str_U8
#define SB_PATTERN_EL_TYPE const U8
#include "secret_buffer_parse_match_str.c"
#undef SB_PARSE_MATCH_STR_FN
#undef SB_PATTERN_EL_TYPE

#define SB_PARSE_MATCH_STR_FN sb_parse_match_str_I32
#define SB_PATTERN_EL_TYPE const I32
#include "secret_buffer_parse_match_str.c"
#undef SB_PARSE_MATCH_STR_FN
#undef SB_PATTERN_EL_TYPE

/* Pack / Unpack ---------------------------------------------------------------------------
 *
 * These implement a subset of perl's pack/unpack notation, for framing secrets.
 * The integer codes are the same as perl's, except:
 *   'w' accepts '<' or '>' to select little-endian or big-endian (default) base128,
 *   'W' is the ASN.1 DER length encoding, rather than perl's "wide character",
 *   'a' unpacks as a Span of the buffer rather than a copy of the bytes,
 *   and lengths or repeat counts that exceed the data are an error, rather than truncating.
 */

/* One item of a pack format, as returned by sb_pack_next_item */
typedef struct sb_pack_item {
   U8 code;             /* format letter, or '(' for a group */
   int n_bytes;         /* width of fixed-size integers, else 0 */
   bool is_signed;
   int endian;          /* -1 little-endian, 0 host order, 1 big-endian */
   bool has_count;      /* a repeat count (digits or '*') was given */
   bool star;           /* the repeat count was '*' */
   size_t count;        /* repeat count, 1 if none was given */
   const U8 *sub_fmt;   /* body of a '(' group */
   size_t sub_fmt_len;
   bool slash;          /* the item was followed by '/' */
} sb_pack_item;

#define SB_PACK_IS_INT(it) ((it)->n_bytes || (it)->code == 'w' || (it)->code == 'W')

/* Parse the next item of a pack format, starting at 'fmt'.
 * Returns the position following the item (and following its '/', if any), or NULL if only
 * whitespace remains.  Errors in the format croak.
 */
static const U8 *sb_pack_next_item(pTHX_ const U8 *fmt, const U8 *fmt_lim,
   int default_endian, int recursion_lim, sb_pack_item *it
) {
   while (fmt < fmt_lim && isSPACE(*fmt))
      fmt++;
   if (fmt >= fmt_lim)
      return NULL;
   Zero(it, 1, sb_pack_item);
   it->code= *fmt++;
   it->endian= default_endian;
   it->count= 1;
   switch (it->code) {
   case 'c': it->n_bytes= 1; it->is_signed= true; break;
   case 'C': it->n_bytes= 1; break;
   case 's': it->n_bytes= 2; it->is_signed= true; break;
   case 'S': it->n_bytes= 2; break;
   case 'l': it->n_bytes= 4; it->is_signed= true; break;
   case 'L': it->n_bytes= 4; break;
   case 'q': it->n_bytes= 8; it->is_signed= true; break;
   case 'Q': it->n_bytes= 8; break;
   case 'v': it->n_bytes= 2; it->endian= -1; break;
   case 'V': it->n_bytes= 4; it->endian= -1; break;
   case 'n': it->n_bytes= 2; it->endian=  1; break;
   case 'N': it->n_bytes= 4; it->endian=  1; break;
   case 'w': break; /* base128, big-endian unless endian < 0 */
   case 'W': break; /* ASN.1 DER length */
   case 'a': break; /* bytes */
   case 'x': break; /* NUL bytes */
   case '(': {
         /* find the end of the parenthetical expression */
         int depth= 1;
         if (depth > recursion_lim)
            croak("Parenthetical expressions nested too deeply");
         it->sub_fmt= fmt;
         while (fmt < fmt_lim) {
            if (*fmt == ')') {
               if (!--depth) break;
            }
            else if (*fmt == '(') {
               if (++depth > recursion_lim)
                  croak("Parenthetical expressions nested too deeply");
            }
            fmt++;
         }
         if (depth != 0)
            croak("Unmatched '(' in pack format");
         it->sub_fmt_len= fmt - it->sub_fmt;
         fmt++; /* skip ')' */
      }
      break;
   case ')': croak("Unmatched ')' in pack format");
   default:
      croak("unsupported pack notation at '%c'", it->code);
   }
   /* Endian modifier.  Perl allows these on sSlLqQ and groups.  'w' is an extension. */
   if (fmt < fmt_lim && (*fmt == '>' || *fmt == '<')) {
      if (!strchr("sSlLqQw(", it->code))
         croak("'%c' allowed only after types sSlLqQw( in pack format", *fmt);
      it->endian= (*fmt == '>')? 1 : -1;
      fmt++;
   }
   /* Repetition count: '*', digits, or digits in brackets */
   if (fmt < fmt_lim && *fmt == '*') {
      it->has_count= it->star= true;
      fmt++;
   }
   else if (fmt < fmt_lim && (*fmt == '[' || isDIGIT(*fmt))) {
      bool bracketed= *fmt == '[';
      const U8 *digits= bracketed? fmt + 1 : fmt;
      size_t n= 0;
      for (fmt= digits; fmt < fmt_lim && isDIGIT(*fmt); fmt++) {
         if (n > ((size_t)-1 - 9) / 10)
            croak("repeat count overflows size_t");
         n= n * 10 + (*fmt - '0');
      }
      if (fmt == digits)
         croak("missing digits after '['");
      if (bracketed) {
         if (fmt >= fmt_lim || *fmt != ']')
            croak("expected ']'");
         fmt++;
      }
      it->has_count= true;
      it->count= n;
   }
   /* A '/' means this integer is the length or repeat count of the next item */
   if (fmt < fmt_lim && *fmt == '/') {
      if (!SB_PACK_IS_INT(it) || it->has_count)
         croak("'/' must follow a single integer item, like 'N/a*'");
      it->slash= true;
      fmt++;
   }
   return fmt;
}

/* Parse the item following a '/', and check that it may be used there */
static const U8 *sb_pack_next_slash_item(pTHX_ const U8 *fmt, const U8 *fmt_lim,
   int default_endian, int recursion_lim, sb_pack_item *it
) {
   fmt= sb_pack_next_item(aTHX_ fmt, fmt_lim, default_endian, recursion_lim, it);
   if (!fmt)
      croak("Code missing after '/' in pack format");
   /* The length replaces the repeat count, but perl allows 'a*' as a reminder of that */
   if (it->has_count && !(it->star && it->code == 'a'))
      croak("Count after length/code in pack format");
   if (it->slash)
      croak("'/' may not follow '/' in pack format");
   return fmt;
}

/* Unpack one integer described by 'it' into a new SV.
 * Returns false (with p->error set) if the span does not hold a complete integer.
 */
static bool sb_unpack_int(pTHX_ secret_buffer_parse *p, const sb_pack_item *it, SV **out) {
   UV uv;
   SV *val= NULL;
   if (it->code == 'w' || it->code == 'W') {
      bool ok= it->code == 'W'? secret_buffer_parse_uv_asn1_der_length(p, &uv)
         : it->endian < 0?      secret_buffer_parse_uv_base128le(p, &uv)
         :                      secret_buffer_parse_uv_base128be(p, &uv);
      if (!ok)
         return false; /* p->error is already set */
      *out= newSVuv(uv);
      return true;
   }
   if ((size_t)(p->lim - p->pos) < (size_t) it->n_bytes) {
      SB_PARSE_TRUNCATED(p, "End of span", it->n_bytes - (p->lim - p->pos));
      return false;
   }
   switch (it->n_bytes) {
   case 1:
      val= newSViv(it->is_signed? (IV)(I8) *p->pos : (IV)(U8) *p->pos);
      break;
   case 2: {
         U16 x;
         memcpy((void*)&x, p->pos, sizeof(x));
         if (it->endian < 0) x= le16toh(x);
         else if (it->endian > 0) x= be16toh(x);
         val= newSViv(it->is_signed? (IV)(I16) x : (IV) x);
      }
      break;
   case 4: {
         U32 x;
         memcpy((void*)&x, p->pos, sizeof(x));
         if (it->endian < 0) x= le32toh(x);
         else if (it->endian > 0) x= be32toh(x);
         val= it->is_signed? newSViv((I32)x) : newSVuv(x);
      }
      break;
   case 8: {
         uint64_t x;
         memcpy((void*)&x, p->pos, sizeof(x));
         if (it->endian < 0) x= le64toh(x);
         else if (it->endian > 0) x= be64toh(x);
#if UVSIZE >= 8 && IVSIZE >= 8
         val= it->is_signed? newSViv((int64_t)x) : newSVuv(x);
#else
         /* does the value fit in UV/IV anyway? */
         if (!it->is_signed && (uint64_t)(UV)x == x)
            val= newSVuv((UV)x);
         else if (it->is_signed && (int64_t)(IV)(int64_t)x == (int64_t)x)
            val= newSViv((IV)x);
         else {
            /* automatically use BigInt instead of croaking if Q isn't supported by perl */
            SV **sp;
            SV *hex;
            int count;
            bool negative= false;

            if (it->is_signed && (x >> 63)) {
               x= ~x + 1; /* twos complement */
               negative= true;
            }
            hex= sv_2mortal(newSVpvf(
               negative? "-0x%08lX%08lX" : "0x%08lX%08lX",
               (unsigned long)((x >> 32) & 0xFFFFFFFFul),
               (unsigned long)(x & 0xFFFFFFFFul)));
            load_module(PERL_LOADMOD_NOIMPORT, newSVpvs("Math::BigInt"), NULL, NULL);
            /* load_module can run perl code, so fetch the stack pointer afterward */
            SPAGAIN;
            ENTER;
            SAVETMPS;

            PUSHMARK(SP);
            EXTEND(SP, 2);
            PUSHs(sv_2mortal(newSVpvs("Math::BigInt")));
            PUSHs(hex);
            PUTBACK;
            count= call_method("new", G_SCALAR);
            SPAGAIN;
            if (count == 1)
               val= SvREFCNT_inc(POPs);
            PUTBACK;
            FREETMPS;
            LEAVE;
            if (count != 1)
               croak("Math::BigInt->new did not return a scalar");
         }
#endif
      }
      break;
   default:
      croak("BUG");
   }
   p->pos += it->n_bytes;
   *out= val;
   return true;
}

static bool sb_unpack_item(pTHX_ secret_buffer_parse *p, const sb_pack_item *it, AV *dst, int recursion_lim);

/* Perform a subset of perl's "unpack" on a span of a secret buffer.
 * Errors or unsupported syntax in `fmt` throw exceptions.
 * Errors in the data being parsed set p->error and return false.
 * `dst` (the destination AV) must be suitable for `av_push_simple` (non-magical).
 * `default_endian` is 0 for host order, -1 for little-endian, and 1 for big-endian.
 * `recursion_lim` should be set to an initial value like 64, that prevents excessive
 *    recursion when processing () sub-expressions.
 */
static bool sb_parse_unpack(secret_buffer_parse *p, const U8 *fmt, size_t fmt_len, AV *dst, int default_endian, int recursion_lim) {
   dTHX;
   const U8 *fmt_lim= fmt + fmt_len;
   sb_pack_item it, next;
   while ((fmt= sb_pack_next_item(aTHX_ fmt, fmt_lim, default_endian, recursion_lim, &it))) {
      if (it.slash) {
         /* unpack an integer, then use it as the length or repeat count of the next item */
         SV *count_sv= NULL;
         UV count;
         fmt= sb_pack_next_slash_item(aTHX_ fmt, fmt_lim, default_endian, recursion_lim, &next);
         if (!sb_unpack_int(aTHX_ p, &it, &count_sv))
            return false;
         /* On perls with 32-bit IV, a 'Q' could return a BigInt, which can't be a count */
         if (SvUOK(count_sv))
            count= SvUV(count_sv);
         else if (SvIOK(count_sv) && SvIV(count_sv) >= 0)
            count= (UV) SvIV(count_sv);
         else {
            SvREFCNT_dec(count_sv);
            SB_PARSE_ERROR(p, "Negative value or overflow in length before '/'");
            return false;
         }
         SvREFCNT_dec(count_sv);
         if ((UV)(size_t) count != count) {
            SB_PARSE_ERROR(p, "Length before '/' does not fit in size_t");
            return false;
         }
         next.star= false;
         next.has_count= true;
         next.count= (size_t) count;
         if (!sb_unpack_item(aTHX_ p, &next, dst, recursion_lim))
            return false;
      }
      else if (!sb_unpack_item(aTHX_ p, &it, dst, recursion_lim))
         return false;
   }
   return true;
}

/* Unpack one item (with its repetitions) from the span. */
static bool sb_unpack_item(pTHX_ secret_buffer_parse *p, const sb_pack_item *it, AV *dst, int recursion_lim) {
   size_t i, n, ofs;
   SV *val;
   switch (it->code) {
   case '(':
      if (it->star) {
         /* repeat until the end of the span.  Each repetition must complete. */
         while (p->pos < p->lim) {
            const U8 *start= p->pos;
            if (!sb_parse_unpack(p, it->sub_fmt, it->sub_fmt_len, dst, it->endian, recursion_lim-1))
               return false;
            if (p->pos == start)
               croak("Group repeated with '*' must consume bytes");
         }
      }
      else {
         for (i= 0; i < it->count; i++)
            if (!sb_parse_unpack(p, it->sub_fmt, it->sub_fmt_len, dst, it->endian, recursion_lim-1))
               return false;
      }
      return true;
   case 'x':
      n= it->star? (size_t)(p->lim - p->pos) : it->count;
      if (n > (size_t)(p->lim - p->pos)) {
         SB_PARSE_TRUNCATED(p, "End of span", n - (size_t)(p->lim - p->pos));
         return false;
      }
      p->pos += n;
      return true;
   case 'a':
      /* A Span needs a SecretBuffer to refer to */
      if (!p->sbuf)
         croak("'a' in an unpack format requires a SecretBuffer or Span");
      n= it->star? (size_t)(p->lim - p->pos) : it->count;
      if (n > (size_t)(p->lim - p->pos)) {
         SB_PARSE_TRUNCATED(p, "Length exceeds end of Span", n - (size_t)(p->lim - p->pos));
         return false;
      }
      ofs= p->pos - (const U8*) p->sbuf->data;
      av_push_simple(dst, SvREFCNT_inc(secret_buffer_span_new_obj(p->sbuf, ofs, ofs + n, 0)));
      p->pos += n;
      return true;
   default:
      /* Integers.  '*' means as many as the span holds, and it must hold a whole number. */
      for (i= 0; it->star? p->pos < p->lim : i < it->count; i++) {
         if (!sb_unpack_int(aTHX_ p, it, &val))
            return false;
         av_push_simple(dst, val);
      }
      return true;
   }
}

/* Read a perl value as an integer, split into sign and magnitude.
 * Croaks if it isn't an integer within the range of IV or UV.
 */
static void sb_pack_sv_to_int(pTHX_ SV *sv, U8 code, bool *neg, UV *mag) {
   /* Work on a plain copy, so that tied values and objects like Math::BigInt
    * are fetched or stringified only once */
   if (SvGMAGICAL(sv))
      sv= sv_mortalcopy(sv);
   if (SvROK(sv))
      sv= sv_2mortal(newSVpv(SvPV_nolen(sv), 0));
   if (!looks_like_number(sv))
      croak("Value for '%c' in append_pack is not a number", code);
   (void) SvIV(sv); /* sets IOK only if the value is an integer which fits IV or UV */
   if (!SvIOK(sv))
      croak("Value for '%c' in append_pack is not an integer in the range of IV/UV", code);
   if (SvIsUV(sv)) {
      *neg= false;
      *mag= SvUVX(sv);
   }
   else {
      IV iv= SvIVX(sv);
      *neg= iv < 0;
      *mag= *neg? (UV)0 - (UV)iv : (UV)iv;
   }
}

/* Append one integer described by 'it' to 'dst'.
 * Values outside the range of the type croak, rather than wrapping like perl's pack,
 * because a wrapped length would silently corrupt the framing.
 */
static void sb_pack_int(pTHX_ secret_buffer *dst, const sb_pack_item *it, bool neg, UV mag) {
   int bits= it->n_bytes * 8;
   uint64_t x;
   size_t ofs;
   if (it->code == 'w' || it->code == 'W') {
      if (neg)
         croak("Negative value for '%c' in append_pack", it->code);
      if (it->code == 'W')
         secret_buffer_append_uv_asn1_der_length(dst, mag);
      else if (it->endian < 0)
         secret_buffer_append_uv_base128le(dst, mag);
      else
         secret_buffer_append_uv_base128be(dst, mag);
      return;
   }
   /* range check, only needed when the type is narrower than UV */
   if (!it->is_signed) {
      if (neg || (bits < (int)(sizeof(UV)*8) && (mag >> bits)))
         croak("Value out of range for '%c' in append_pack", it->code);
   }
   else if (bits <= (int)(sizeof(UV)*8)) {
      UV lim= (UV)1 << (bits-1);
      if (neg? mag > lim : mag >= lim)
         croak("Value out of range for '%c' in append_pack", it->code);
   }
   x= neg? (uint64_t)0 - (uint64_t)mag : (uint64_t)mag;
   ofs= dst->len;
   secret_buffer_set_len(dst, ofs + it->n_bytes);
   switch (it->n_bytes) {
   case 1:
      dst->data[ofs]= (char)(U8) x;
      break;
   case 2: {
         U16 v= (U16) x;
         if (it->endian < 0) v= htole16(v);
         else if (it->endian > 0) v= htobe16(v);
         memcpy(dst->data + ofs, &v, sizeof(v));
      }
      break;
   case 4: {
         U32 v= (U32) x;
         if (it->endian < 0) v= htole32(v);
         else if (it->endian > 0) v= htobe32(v);
         memcpy(dst->data + ofs, &v, sizeof(v));
      }
      break;
   case 8:
      if (it->endian < 0) x= htole64(x);
      else if (it->endian > 0) x= htobe64(x);
      memcpy(dst->data + ofs, &x, sizeof(x));
      break;
   default:
      croak("BUG");
   }
}

/* State of an append_pack operation */
typedef struct sb_pack_ctx {
   secret_buffer *dst;
   size_t orig_len;      /* length of dst before appending, restored on failure */
   bool committed;
   SV **args;
   size_t n_args, arg_pos;
} sb_pack_ctx;

static SV *sb_pack_next_arg(pTHX_ sb_pack_ctx *ctx) {
   if (ctx->arg_pos >= ctx->n_args)
      croak("Not enough arguments for append_pack format");
   return ctx->args[ctx->arg_pos++];
}

/* Append bytes of an 'a' item.  'n' is the number of bytes, padding with NUL or truncating
 * as needed, like perl's pack, or (size_t)-1 for the whole value.  If 'len_item' is given,
 * the number of bytes is written first using that integer type.
 */
static void sb_pack_bytes(pTHX_ sb_pack_ctx *ctx, SV *arg, size_t n, const sb_pack_item *len_item) {
   secret_buffer *dst= ctx->dst;
   STRLEN len;
   const char *src= secret_buffer_SvPVbyte(arg, &len);
   bool aliased= sb_points_into(dst, src);
   size_t src_ofs= 0, ofs;
   /* If the argument refers to the destination buffer, its pointer is about to be
    * invalidated by reallocation, so remember it as an offset.  Also limit it to the bytes
    * that existed before this append_pack began. */
   if (aliased) {
      src_ofs= src - dst->data;
      if (src_ofs >= ctx->orig_len)
         len= 0;
      else if (len > ctx->orig_len - src_ofs)
         len= ctx->orig_len - src_ofs;
   }
   if (n == (size_t)-1)
      n= len;
   if (len_item)
      sb_pack_int(aTHX_ dst, len_item, false, (UV) n);
   ofs= dst->len;
   secret_buffer_set_len(dst, ofs + n); /* new bytes are zeroed, which provides the padding */
   if (aliased)
      src= dst->data + src_ofs;
   /* the destination is beyond orig_len, so it never overlaps an aliased source */
   if (n && len)
      memcpy(dst->data + ofs, src, n < len? n : len);
}

/* Append the bytes described by a pack format to ctx->dst, taking values from ctx->args.
 * Errors croak.
 */
static void sb_append_pack(pTHX_ sb_pack_ctx *ctx, const U8 *fmt, size_t fmt_len,
   int default_endian, int recursion_lim
) {
   const U8 *fmt_lim= fmt + fmt_len;
   sb_pack_item it, next;
   size_t i;
   bool neg;
   UV mag;
   while ((fmt= sb_pack_next_item(aTHX_ fmt, fmt_lim, default_endian, recursion_lim, &it))) {
      if (it.slash) {
         /* length-prefixed bytes, like 'N/a*' */
         fmt= sb_pack_next_slash_item(aTHX_ fmt, fmt_lim, default_endian, recursion_lim, &next);
         if (next.code != 'a')
            croak("append_pack only supports 'a' after '/'");
         sb_pack_bytes(aTHX_ ctx, sb_pack_next_arg(aTHX_ ctx), (size_t)-1, &it);
         continue;
      }
      switch (it.code) {
      case '(':
         if (it.star) {
            /* repeat while arguments remain */
            while (ctx->arg_pos < ctx->n_args) {
               size_t start= ctx->arg_pos;
               sb_append_pack(aTHX_ ctx, it.sub_fmt, it.sub_fmt_len, it.endian, recursion_lim-1);
               if (ctx->arg_pos == start)
                  croak("Group repeated with '*' must consume arguments");
            }
         }
         else {
            for (i= 0; i < it.count; i++)
               sb_append_pack(aTHX_ ctx, it.sub_fmt, it.sub_fmt_len, it.endian, recursion_lim-1);
         }
         break;
      case 'x':
         if (it.star)
            croak("'x*' is not supported by append_pack");
         secret_buffer_set_len(ctx->dst, ctx->dst->len + it.count); /* new bytes are zeroed */
         break;
      case 'a':
         sb_pack_bytes(aTHX_ ctx, sb_pack_next_arg(aTHX_ ctx), it.star? (size_t)-1 : it.count, NULL);
         break;
      default:
         /* Integers.  '*' means all remaining arguments. */
         for (i= 0; it.star? ctx->arg_pos < ctx->n_args : i < it.count; i++) {
            sb_pack_sv_to_int(aTHX_ sb_pack_next_arg(aTHX_ ctx), it.code, &neg, &mag);
            sb_pack_int(aTHX_ ctx->dst, &it, neg, mag);
         }
      }
   }
}

/* Runs when leaving the scope of secret_buffer_append_pack, including by exception.
 * If the append did not complete, remove (and wipe) the partial output.
 */
static void sb_pack_ctx_rollback(pTHX_ void *p) {
   sb_pack_ctx *ctx= (sb_pack_ctx*) p;
   if (!ctx->committed && ctx->dst->len > ctx->orig_len)
      secret_buffer_set_len(ctx->dst, ctx->orig_len);
}

/* Public API --------------------------------------------------------------*/

/* Unpack values from the span described by 'parse', according to a pack format.
 * See Crypt::SecretBuffer::Span->unpack for the supported notation.
 * Integers are pushed onto 'dst' as IV/UV scalars, and 'a' items as Span objects.
 * On success, returns true and advances parse->pos.  If the data does not match the format,
 * returns false, sets parse->error, and leaves parse->pos and 'dst' as they were.
 * Croaks if the format is invalid.
 */
bool secret_buffer_parse_packed(secret_buffer_parse *parse, const char *fmt, size_t fmt_len, AV *dst) {
   dTHX;
   const U8 *orig_pos= parse->pos;
   SSize_t orig_fill= av_len(dst);
   if (sb_parse_unpack(parse, (const U8*) fmt, fmt_len, dst, 0, 64 /* recursion limit */)) {
      SB_PARSE_CLEAR_ERROR(parse);
      return true;
   }
   parse->pos= orig_pos;
   av_fill(dst, orig_fill); /* frees the partial results */
   return false;
}

/* Append to 'buf' the bytes described by a pack format, taking values from 'args'.
 * See Crypt::SecretBuffer->append_pack for the supported notation.
 * 'args' may be a pointer into the perl stack.  Arguments for 'a' items can be anything
 * accepted by secret_buffer_SvPVbyte, including 'buf' itself or a Span of it, which refer
 * to the content of 'buf' before the call.
 * Croaks on any error, in which case 'buf' keeps its original length, though its capacity
 * may have grown.  Bytes written before the error are wiped.
 */
void secret_buffer_append_pack(secret_buffer *buf, const char *fmt, size_t fmt_len, SV **args, size_t n_args) {
   dTHX;
   sb_pack_ctx *ctx;
   ENTER;
   Newxz(ctx, 1, sb_pack_ctx);
   SAVEFREEPV(ctx);
   ctx->dst= buf;
   ctx->orig_len= buf->len;
   ctx->n_args= n_args;
   /* Copy the argument pointers, because tied or overloaded arguments run perl code
    * which could reallocate the perl stack. */
   if (n_args) {
      Newx(ctx->args, n_args, SV*);
      SAVEFREEPV(ctx->args);
      Copy(args, ctx->args, n_args, SV*);
   }
   /* registered last, so on an exception it runs before the allocations are freed */
   SAVEDESTRUCTOR_X(sb_pack_ctx_rollback, ctx);
   sb_append_pack(aTHX_ ctx, (const U8*) fmt, fmt_len, 0, 64 /* recursion limit */);
   if (ctx->arg_pos < n_args)
      croak("Too many arguments for append_pack format");
   ctx->committed= true;
   LEAVE;
}
