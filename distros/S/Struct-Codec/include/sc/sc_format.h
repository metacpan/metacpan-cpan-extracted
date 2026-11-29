#ifndef SC_FORMAT_H
#define SC_FORMAT_H

/* sc_format.h - what the bytes mean.
 *
 * Header: 'S', the format version as a digit, and 8 (floats are IEEE doubles,
 * little-endian). Then one value. Each value is one tag byte, with small
 * integers and short strings folded into the tag; a hash key has no tag, just
 * a varint of (length << 1 | utf8) and the bytes. Integers and offsets are
 * LEB128 varints, so nothing depends on the machine that wrote the stream.
 *
 * A float a double cannot hold exactly (long double and quadmath perls) is
 * written as decimal digits under SC_T_NV_STR; see sc_codec.h.
 *
 * TRACK (0x80) on a tag means it is referenced again later. The encoder sets
 * it after the fact, which is why it buffers the whole stream. REFP names a
 * tracked tag as a NEW reference to the same referent; ALIAS names it as the
 * SAME SV in another slot, and may only name a scalar.
 *
 * Regexps, ties, subs, globs, formats and handles are referents: they follow
 * a REF or OBJECT tag. A tied scalar and a glob may also sit in a slot.
 *
 * FROZEN is an object written by its class's FREEZE: the class, a count and
 * FREEZE's values. Decoding calls THAW with them (the Types::Serialiser
 * protocol). A reference back to the object from inside its own values is
 * refused on both sides, since THAW runs only after they exist.
 *
 * Not in the format: compression, weak references (they come back strong),
 * dualvars (the string wins), closures (refused), or compatibility with any
 * other serialiser.
 */

#define SC_MAGIC      'S'
#define SC_VERSION    '1'
#define SC_HDR_LEN    3
#define SC_FLOAT      8       /* the third header byte: IEEE double, 8 bytes */
#define SC_NV_BYTES   8

#define SC_TRACK      0x80u
#define SC_KIND(t)    ((unsigned char)((t) & 0x7Fu))

/* small integers: the tag IS the value */
#define SC_T_SMALL_POS   0x00u   /* 0x00..0x0F  ->  0..15   */
#define SC_T_SMALL_NEG   0x10u   /* 0x10..0x1F  -> -16..-1  */
#define SC_SMALL_MAX     15
#define SC_SMALL_MIN     (-16)

#define SC_T_UV          0x20u   /* varint                             */
#define SC_T_NEG         0x21u   /* varint of -(iv + 1): -1 is 0, and IV_MIN fits */
#define SC_T_NV          0x22u   /* 8 bytes: IEEE double, little-endian */
#define SC_T_UNDEF       0x23u
#define SC_T_TRUE        0x24u   /* only written where SvIsBOOL exists; an older */
#define SC_T_FALSE       0x25u   /* perl decodes them as 1 and ""               */
#define SC_T_BYTES       0x26u   /* varint length, bytes               */
#define SC_T_UTF8        0x27u   /* varint length, bytes, SvUTF8 on    */
#define SC_T_REF         0x28u   /* the referent follows               */
#define SC_T_OBJECT      0x29u   /* class as a key (len<<1|utf8, bytes), then the referent */
#define SC_T_HASH        0x2Au   /* varint count, then count * (key, value) */
#define SC_T_ARRAY       0x2Bu   /* varint count, then count values    */
#define SC_T_REFP        0x2Cu   /* varint offset of a TRACKed tag: a NEW reference to it */
#define SC_T_ALIAS       0x2Du   /* varint offset of a TRACKed tag: the SAME SV */

/* referents that are not data; each follows a REF or OBJECT tag */
#define SC_T_REGEXP      0x2Eu   /* pattern as a key (len<<1|utf8), flag letters as a key */
#define SC_T_TIED_SCALAR 0x2Fu   /* the tie object, as a value; legal in a slot too */
#define SC_T_TIED_ARRAY  0x30u   /* the tie object, as a value; contents not stored */
#define SC_T_TIED_HASH   0x31u   /* the tie object, as a value; contents not stored */
#define SC_T_CODE_NAME   0x32u   /* fully-qualified name as a key             */
#define SC_T_CODE_SRC    0x33u   /* B::Deparse body as a key; needs $Struct::Codec::Eval */
#define SC_T_GLOB        0x34u   /* the glob's name as a key; legal in a slot too */
#define SC_T_FD_GLOB     0x35u   /* one byte IoTYPE, varint descriptor; a glob    */
#define SC_T_FD_IO       0x36u   /* the same, coming back as the IO alone        */
#define SC_T_FORMAT      0x37u   /* the format's glob name as a key              */
#define SC_T_NV_STR      0x38u   /* varint length, decimal digits: an NV no double holds */
#define SC_T_FROZEN      0x39u   /* class as a key, varint count, then count values: FREEZE's */
/* 0x3A..0x3F reserved and refused */

/* binary128's 36 digits plus sign, point and exponent fit easily; a longer
 * one on the wire is corrupt input and refused. */
#define SC_NV_STR_MAX    63

/* short strings: the length is in the low five bits */
#define SC_T_SHORT_BYTES 0x40u   /* 0x40..0x5F */
#define SC_T_SHORT_UTF8  0x60u   /* 0x60..0x7F */
#define SC_SHORT_MAX     31
#define SC_SHORT_LEN(t)  ((STRLEN)((t) & 0x1Fu))

/* ten 7-bit groups cover a 64-bit UV; more is corrupt input */
#define SC_VARINT_MAX    10

/* a croak, not a C stack overflow, on either side */
#define SC_DEPTH_MAX     4096

#endif /* SC_FORMAT_H */
