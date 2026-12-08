#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use TestGeneratedC;
use v5.20;
use warnings;
use CodeGen::Cpppp::Enum;
use CodeGen::Cpppp::Output;

# See TestGeneratedC for the meaning of 'body' and 'wrapper'.
# The agreement of this algorithm with the others, for a variety of enums and
# options, is tested in 35-enum-bsearch.t

sub hash_enum { CodeGen::Cpppp::Enum->new(algorithm => 'hashtable', @_) }

# Without a helper_section, the tables are followed by a static copy of the
# function shared by every enum.  The value table stays in the order declared.
generated_c_ok('hashtable, static helper',
   code => enum_api(hash_enum(prefix => 'THING_',
         values => [ [ B => 5 ], 'C', [ A => 10 ], [ XX => 6 ], [ D => 10 ] ])),
   expect => <<'C',
@body
#define THING_B  5
#define THING_C  6
#define THING_A  10
#define THING_XX 6
#define THING_D  10
@end
@body
const struct { const char *name; const int value; }
   thing_value_table[] = {
      { "THING_B",  THING_B },
      { "THING_C",  THING_C },
      { "THING_A",  THING_A },
      { "THING_XX", THING_XX },
      { "THING_D",  THING_D }
   };
@end
@body
const unsigned short thing_name_hash[] = {
   33, 1, 7, 2, 0, 1, 0, 2, 10, 10, 4, 10, 3
};
@end
#ifndef CPPPP_ENUM_HASH_FIND
#define CPPPP_ENUM_HASH_FIND
#include <stddef.h>
#include <stdint.h>
/* Find the 'len' bytes at 'str' among the names of a table of 'count' structs
 * of size 'stride' whose first field is a pointer to a NUL-terminated name,
 * using a perfect hash table generated for those names.
 * 'hash' is: multiplier, bucket mask, slot mask, displacement of each bucket,
 * and then the slots.  A slot is a row number, or a row number plus 'count'
 * if the string is that row's name without its prefix, or larger if empty.
 * The low byte of key_type is 1 to ignore the case of ASCII letters, and the
 * remaining bits (key_type >> 8) are the length of the prefix.
 * The hash is h * multiplier + c for each character (as in D. J. Bernstein's
 * "djb2") finished with the mixing function of A. Appleby's MurmurHash3, and
 * the table is built by the "hash and displace" method of R. Pagh.
 * Returns the row number, or -1 if not found.
 */
@body
static int cpppp_enum_hash_find(const void *table, size_t stride, size_t count,
      const unsigned short *hash, const char *str, size_t len, int key_type)
{
   size_t pos, row, skip= 0;
   const char *name;
   int fold= key_type & 0xFF;
   unsigned c, n;
   uint32_t h= (uint32_t) len;
   #define CPPPP_ENUM_UPPER(c) ((c) - 'a' < 26u? (c) - 32 : (c))
   for (pos= 0; pos < len; pos++) {
      c= (unsigned char) str[pos];
      h= h * hash[0] + (fold? CPPPP_ENUM_UPPER(c) : c);
   }
   h ^= h >> 16;
   h *= 0x85EBCA6BU;
   h ^= h >> 13;
   h *= 0xC2B2AE35U;
   h ^= h >> 16;
   row= hash[4 + hash[1] + (((h >> 16) + hash[3 + (h & hash[1])]) & hash[2])];
   if (row >= count) {
      row -= count;
      skip= (size_t) key_type >> 8;
      if (row >= count)
         return -1;
   }
   name= *(const char * const *)((const char *) table + row * stride) + skip;
   for (pos= 0; pos < len; pos++) {
      c= (unsigned char) str[pos];
      n= (unsigned char) name[pos];
      if (!n || (c != n && (!fold || CPPPP_ENUM_UPPER(c) != CPPPP_ENUM_UPPER(n))))
         return -1;
   }
   #undef CPPPP_ENUM_UPPER
   return name[len]? -1 : (int) row;
}
@end
#endif

const char * thing_name(int value) {
@body
   switch (value) {
   case THING_B:  return thing_value_table[0].name;
   case THING_C:  return thing_value_table[1].name;
   case THING_A:  return thing_value_table[2].name;
   default: return NULL;
   }
@end
}

bool thing_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= cpppp_enum_hash_find(thing_value_table, sizeof thing_value_table[0], 5, thing_name_hash, str, len, 0 /* name */);
   if (test_el >= 0 && value_out) *value_out= thing_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(thing_parse("THING_A", 7, &v) && v == 10);
   CHECK(thing_parse("THING_B", 7, &v) && v == 5);
   CHECK(thing_parse("THING_C", 7, &v) && v == 6);
   CHECK(thing_parse("THING_D", 7, &v) && v == 10);
   CHECK(thing_parse("THING_XX", 8, &v) && v == 6);
   CHECK(thing_parse("THING_XX", 8, NULL));
   /* strings are delimited by length, not NUL */
   CHECK(thing_parse("THING_XXX", 8, &v) && v == 6);
   CHECK(!thing_parse("THING_XX", 7, &v));
   CHECK(!thing_parse("THING_E", 7, &v));
   CHECK(!thing_parse("thing_a", 7, &v));
   CHECK(!thing_parse("A", 1, &v));
   CHECK(!thing_parse("", 0, &v));
   CHECK(strcmp(thing_name(5), "THING_B") == 0);
   CHECK(thing_name(7) == NULL);
C
);

# With a helper_section, each enum gets an 'extern' declaration and the
# function is written once to that section of the output.
my $output= CodeGen::Cpppp::Output->new;
$output->declare_sections('enum_helpers');
sub helpers { +{ 'helpers.c' => $output->get('enum_helpers') } }

# The table has an entry for each name with and without its prefix
my $code= enum_api(hash_enum(helper_section => 'enum_helpers', values => [qw( Shape_Circle Shape_Square Shape_Tri )]),
   caseless => 1, prefixless => 1, output => $output);
generated_c_ok('hashtable, caseless and prefixless',
   code => $code,
   files => helpers(),
   expect => <<'C',
@body
#define Shape_Circle 0
#define Shape_Square 1
#define Shape_Tri    2
@end
@body
const struct { const char *name; const int value; }
   shape_value_table[] = {
      { "Shape_Circle", Shape_Circle },
      { "Shape_Square", Shape_Square },
      { "Shape_Tri",    Shape_Tri }
   };
@end
@body
const unsigned short shape_name_hash_caseless_prefixless[] = {
   33, 1, 7, 0, 0, 4, 2, 0, 1, 5, 6, 3, 6
};
@end
#ifndef CPPPP_ENUM_HASH_FIND
#define CPPPP_ENUM_HASH_FIND
#include <stddef.h>
@body
extern int cpppp_enum_hash_find(const void *table, size_t stride, size_t count,
      const unsigned short *hash, const char *str, size_t len, int key_type);
@end
#endif

const char * shape_name(int value) {
@body
   switch (value) {
   case Shape_Circle: return shape_value_table[0].name;
   case Shape_Square: return shape_value_table[1].name;
   case Shape_Tri:    return shape_value_table[2].name;
   default: return NULL;
   }
@end
}

bool shape_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= cpppp_enum_hash_find(shape_value_table, sizeof shape_value_table[0], 3, shape_name_hash_caseless_prefixless, str, len, (6 << 8) | 1 /* name with or without prefix, ignoring case */);
   if (test_el >= 0 && value_out) *value_out= shape_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(shape_parse("Shape_Circle", 12, &v) && v == Shape_Circle);
   CHECK(shape_parse("SHAPE_SQUARE", 12, &v) && v == Shape_Square);
   CHECK(shape_parse("tRI", 3, &v) && v == Shape_Tri);
   CHECK(shape_parse("circle_x", 6, &v) && v == Shape_Circle);
   CHECK(!shape_parse("circus", 6, &v));
   CHECK(!shape_parse("Shape_", 6, &v));
   CHECK(!shape_parse("Shape_Shape_Tri", 15, &v));
   CHECK(!shape_parse("a string much longer than any name", 34, &v));
   CHECK(!shape_parse("", 0, &v));
   CHECK(strcmp(shape_name(Shape_Tri), "Shape_Tri") == 0);
C
);

generated_c_ok('helper section',
   code => $output->get('enum_helpers'),
   expect => <<'C',
#include <stddef.h>
#include <stdint.h>
/* Find the 'len' bytes at 'str' among the names of a table of 'count' structs
 * of size 'stride' whose first field is a pointer to a NUL-terminated name,
 * using a perfect hash table generated for those names.
 * 'hash' is: multiplier, bucket mask, slot mask, displacement of each bucket,
 * and then the slots.  A slot is a row number, or a row number plus 'count'
 * if the string is that row's name without its prefix, or larger if empty.
 * The low byte of key_type is 1 to ignore the case of ASCII letters, and the
 * remaining bits (key_type >> 8) are the length of the prefix.
 * The hash is h * multiplier + c for each character (as in D. J. Bernstein's
 * "djb2") finished with the mixing function of A. Appleby's MurmurHash3, and
 * the table is built by the "hash and displace" method of R. Pagh.
 * Returns the row number, or -1 if not found.
 */
@body
int cpppp_enum_hash_find(const void *table, size_t stride, size_t count,
      const unsigned short *hash, const char *str, size_t len, int key_type)
{
   size_t pos, row, skip= 0;
   const char *name;
   int fold= key_type & 0xFF;
   unsigned c, n;
   uint32_t h= (uint32_t) len;
   #define CPPPP_ENUM_UPPER(c) ((c) - 'a' < 26u? (c) - 32 : (c))
   for (pos= 0; pos < len; pos++) {
      c= (unsigned char) str[pos];
      h= h * hash[0] + (fold? CPPPP_ENUM_UPPER(c) : c);
   }
   h ^= h >> 16;
   h *= 0x85EBCA6BU;
   h ^= h >> 13;
   h *= 0xC2B2AE35U;
   h ^= h >> 16;
   row= hash[4 + hash[1] + (((h >> 16) + hash[3 + (h & hash[1])]) & hash[2])];
   if (row >= count) {
      row -= count;
      skip= (size_t) key_type >> 8;
      if (row >= count)
         return -1;
   }
   name= *(const char * const *)((const char *) table + row * stride) + skip;
   for (pos= 0; pos < len; pos++) {
      c= (unsigned char) str[pos];
      n= (unsigned char) name[pos];
      if (!n || (c != n && (!fold || CPPPP_ENUM_UPPER(c) != CPPPP_ENUM_UPPER(n))))
         return -1;
   }
   #undef CPPPP_ENUM_UPPER
   return name[len]? -1 : (int) row;
}
@end
C
);

subtest options => sub {
   my $e= hash_enum(values => [qw( T_b T_C T_a )]);
   like( $e->generate_static_tables, qr/^const unsigned short t_name_hash\[\]/m, 'table name' );
   like( $e->generate_static_tables(caseless => 1), qr/^const unsigned short t_name_hash_caseless\[\]/m,
      'table name for caseless option' );
   $e->prefixless(1);
   like( $e->generate_static_tables, qr/^const unsigned short t_name_hash_prefixless\[\]/m,
      'table name for prefixless attribute' );
   is( [ split /\n/, $e->generate_lookup_by_name(
            return => 0, str_ptr => 's', len_var => 'n', idx_var => 'i', value_var => 'v') ],
      [ 'int i= cpppp_enum_hash_find(t_value_table, sizeof t_value_table[0], 3, t_name_hash_prefixless, s, n, (2 << 8) | 0 /* name with or without prefix */);',
        'if (i >= 0) v= t_value_table[i].value;',
      ],
      'inline lookup with named variables' );

   # Aliases are allowed, and the first one wins
   $e= hash_enum(values => [ [ Foo => 1 ], [ FOO => 1 ], [ Bar => 3 ] ]);
   ok( eval { $e->generate_static_tables(caseless => 1); 1 }, 'aliases for the same value' ) or diag $@;
   $e->values([ Foo => 1 ], [ FOO => 2 ]);
   like( dies { $e->generate_static_tables(caseless => 1) }, qr/ambiguous/, 'caseless collision with different values' );

   like( dies { hash_enum(values => ['A'], helper_section => 'private')->generate_static_tables },
      qr/requires being called from a template/, 'helper_section outside of a template' );
};

# The perl implementation of the hash has to agree with C on every platform
subtest hash_function => sub {
   is( CodeGen::Cpppp::Enum::_mul32(0xFFFFFFFF, 0xFFFFFFFF), 1, 'mul32 wraps' );
   is( CodeGen::Cpppp::Enum::_mul32(0x12345678, 0x9ABCDEF0), 0x242D2080, 'mul32' );
   is( CodeGen::Cpppp::Enum::_hash32('', 33), 0, 'empty string' );
   # A few hundred names is enough to need many buckets
   my @names= map "N_$_", 1..300;
   my @keys= map [ $names[$_], $_ ], 0..$#names;
   my $hash= CodeGen::Cpppp::Enum::_build_perfect_hash(\@keys, 600);
   ok( $hash, 'built' );
   my ($mul, $bucket_mask, $slot_mask)= @{$hash}[0..2];
   my @found= map {
      my $h= CodeGen::Cpppp::Enum::_hash32($_, $mul);
      $hash->[4 + $bucket_mask + ((($h >> 16) + $hash->[3 + ($h & $bucket_mask)]) & $slot_mask)]
   } @names;
   is( \@found, [ 0..$#names ], 'every name is in its slot' );
   is( scalar(grep $_ == 600, @{$hash}[4+$bucket_mask .. $#$hash]), $slot_mask+1 - @names, 'other slots are empty' );
};

done_testing;
