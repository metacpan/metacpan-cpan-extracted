#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use TestGeneratedC;
use v5.20;
use warnings;
use experimental 'signatures';
use File::Temp;
use CodeGen::Cpppp;
use CodeGen::Cpppp::Enum;
use CodeGen::Cpppp::Template 'create_template';

my $cc= c_compiler();
# Compile a set of C files and run the result, returning its output
sub compile_and_run(%files) {
   my $dir= File::Temp->newdir;
   for (keys %files) {
      open my $fh, '>', "$dir/$_" or die "open: $!";
      print $fh $files{$_};
      close $fh or die "close: $!";
   }
   my @src= map "$dir/$_", grep /\.c$/, sort keys %files;
   my $compile= `$cc -Wall -Werror -o $dir/test @src 2>&1`;
   is( $?, 0, 'compiled' ) or diag $compile;
   return scalar `$dir/test`;
}

sub bsearch_enum { CodeGen::Cpppp::Enum->new(algorithm => 'bsearch', @_) }

# Without a helper_section, the tables are followed by a static copy of the
# function shared by every enum.  The table is sorted by name, with an index
# by value.  A and D are the same value, and A was declared first; likewise
# C and XX.
generated_c_ok('bsearch, static helper',
   code => enum_api(bsearch_enum(prefix => 'THING_',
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
      { "THING_A",  THING_A },
      { "THING_B",  THING_B },
      { "THING_C",  THING_C },
      { "THING_D",  THING_D },
      { "THING_XX", THING_XX }
   };
@end
@body
const unsigned short thing_by_value[] = {
   1, 2, 0
};
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
#include <string.h>
/* Binary search of a table of 'count' structs of size 'stride', for the one
 * whose field at 'key_ofs' matches the 'key_len' bytes at 'key'.
 * 'order' lists the rows of the table in the order being searched, or is NULL
 * if the table itself is in that order.
 * The low byte of key_type describes the field:
 *   0: pointer to a NUL-terminated name
 *   1: same, compared ignoring the case of ASCII letters
 *   2: signed integer of size key_len
 *   3: unsigned integer of size key_len
 * The remaining bits of key_type (key_type >> 8) are a number of bytes to
 * skip at the start of each name.
 * Returns the row number, or -1 if not found.
 */
@body
static int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type)
{
   size_t lo= 0, hi= count, mid, row, pos, skip= (size_t) key_type >> 8;
   const char *rec, *name, *str= (const char *) key;
   int cmp, type= key_type & 0xFF;
   #define CPPPP_ENUM_CMP(T) { T a, b; memcpy(&a, key, sizeof a); \
      memcpy(&b, rec, sizeof b); cmp= a < b? -1 : a > b; }
   #define CPPPP_ENUM_UPPER(c) ((c) >= 'a' && (c) <= 'z'? (c) - 32 : (c))
   while (lo < hi) {
      mid= (lo + hi) / 2;
      row= order? order[mid] : mid;
      rec= (const char *) table + row * stride + key_ofs;
      if (type == 2) {
         if (key_len == sizeof(signed char)) CPPPP_ENUM_CMP(signed char)
         else if (key_len == sizeof(short)) CPPPP_ENUM_CMP(short)
         else if (key_len == sizeof(int)) CPPPP_ENUM_CMP(int)
         else if (key_len == sizeof(long)) CPPPP_ENUM_CMP(long)
         else CPPPP_ENUM_CMP(long long)
      } else if (type == 3) {
         if (key_len == sizeof(unsigned char)) CPPPP_ENUM_CMP(unsigned char)
         else if (key_len == sizeof(unsigned short)) CPPPP_ENUM_CMP(unsigned short)
         else if (key_len == sizeof(unsigned)) CPPPP_ENUM_CMP(unsigned)
         else if (key_len == sizeof(unsigned long)) CPPPP_ENUM_CMP(unsigned long)
         else CPPPP_ENUM_CMP(unsigned long long)
      } else {
         name= *(const char * const *) rec + skip;
         for (pos= 0, cmp= 0; !cmp && pos < key_len; pos++)
            cmp= !name[pos]? 1
               : type? CPPPP_ENUM_UPPER((unsigned char) str[pos]) - CPPPP_ENUM_UPPER((unsigned char) name[pos])
               : (unsigned char) str[pos] - (unsigned char) name[pos];
         if (!cmp && name[key_len])
            cmp= -1;
      }
      if (cmp < 0)
         hi= mid;
      else if (cmp > 0)
         lo= mid + 1;
      else
         return (int) row;
   }
   #undef CPPPP_ENUM_CMP
   #undef CPPPP_ENUM_UPPER
   return -1;
}
@end
#endif

const char * thing_name(int value) {
@body
   int row= cpppp_enum_find(thing_value_table, sizeof thing_value_table[0], 3, thing_by_value,
      (const char *) &thing_value_table[0].value - (const char *) &thing_value_table[0],
      &value, sizeof value, 2 /* signed integer */);
   return row < 0? NULL : thing_value_table[row].name;
@end
}

bool thing_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= cpppp_enum_find(thing_value_table, sizeof thing_value_table[0], 5, NULL, 0, str, len, 0 /* name */);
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
   CHECK(thing_parse("THING_XXX", 8, &v) && v == 6);
   CHECK(!thing_parse("THING_XX", 7, &v));
   CHECK(!thing_parse("THING_E", 7, &v));
   CHECK(!thing_parse("thing_a", 7, &v));
   CHECK(!thing_parse("", 0, &v));
   CHECK(strcmp(thing_name(5), "THING_B") == 0);
   CHECK(strcmp(thing_name(6), "THING_C") == 0);
   CHECK(strcmp(thing_name(10), "THING_A") == 0);
   CHECK(thing_name(7) == NULL);
   CHECK(thing_name(0) == NULL);
   CHECK(thing_name(11) == NULL);
C
);

# With a helper_section, each enum gets an 'extern' declaration and the
# function is written once to that section of the output.
my $output= CodeGen::Cpppp::Output->new;
$output->declare_sections('enum_helpers');
sub helpers { +{ 'helpers.c' => $output->get('enum_helpers') } }

# Names with lowercase can sort differently when compared without case
my $code= enum_api(bsearch_enum(helper_section => 'enum_helpers', values => [qw( T_b T_C T_a )]),
   caseless => 1, prefixless => 1, output => $output);
generated_c_ok('bsearch, caseless and prefixless',
   code => $code,
   files => helpers(),
   expect => <<'C',
@body
#define T_b 0
#define T_C 1
#define T_a 2
@end
@body
const struct { const char *name; const int value; }
   t_value_table[] = {
      { "T_C", T_C },
      { "T_a", T_a },
      { "T_b", T_b }
   };
@end
@body
const unsigned short t_by_name_caseless[] = {
   1, 2, 0
};
@end
@body
const unsigned short t_by_value[] = {
   2, 0, 1
};
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

const char * t_name(int value) {
@body
   int row= cpppp_enum_find(t_value_table, sizeof t_value_table[0], 3, t_by_value,
      (const char *) &t_value_table[0].value - (const char *) &t_value_table[0],
      &value, sizeof value, 2 /* signed integer */);
   return row < 0? NULL : t_value_table[row].name;
@end
}

bool t_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= cpppp_enum_find(t_value_table, sizeof t_value_table[0], 3, t_by_name_caseless, 0, str, len, 1 /* name, ignoring case */);
   if (test_el < 0)
      test_el= cpppp_enum_find(t_value_table, sizeof t_value_table[0], 3, t_by_name_caseless, 0, str, len, (2 << 8) | 1 /* name after prefix, ignoring case */);
   if (test_el >= 0 && value_out) *value_out= t_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(t_parse("T_a", 3, &v) && v == T_a);
   CHECK(t_parse("t_B", 3, &v) && v == T_b);
   CHECK(t_parse("c", 1, &v) && v == T_C);
   CHECK(t_parse("Cc", 1, &v) && v == T_C);
   CHECK(!t_parse("T_", 2, &v));
   CHECK(!t_parse("d", 1, &v));
   CHECK(!t_parse("", 0, &v));
   CHECK(strcmp(t_name(0), "T_b") == 0);
   CHECK(strcmp(t_name(1), "T_C") == 0);
   CHECK(strcmp(t_name(2), "T_a") == 0);
   CHECK(t_name(3) == NULL);
C
);

generated_c_ok('helper section',
   code => $output->get('enum_helpers'),
   expect => <<'C',
#include <stddef.h>
#include <string.h>
/* Binary search of a table of 'count' structs of size 'stride', for the one
 * whose field at 'key_ofs' matches the 'key_len' bytes at 'key'.
 * 'order' lists the rows of the table in the order being searched, or is NULL
 * if the table itself is in that order.
 * The low byte of key_type describes the field:
 *   0: pointer to a NUL-terminated name
 *   1: same, compared ignoring the case of ASCII letters
 *   2: signed integer of size key_len
 *   3: unsigned integer of size key_len
 * The remaining bits of key_type (key_type >> 8) are a number of bytes to
 * skip at the start of each name.
 * Returns the row number, or -1 if not found.
 */
@body
int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type)
{
   size_t lo= 0, hi= count, mid, row, pos, skip= (size_t) key_type >> 8;
   const char *rec, *name, *str= (const char *) key;
   int cmp, type= key_type & 0xFF;
   #define CPPPP_ENUM_CMP(T) { T a, b; memcpy(&a, key, sizeof a); \
      memcpy(&b, rec, sizeof b); cmp= a < b? -1 : a > b; }
   #define CPPPP_ENUM_UPPER(c) ((c) >= 'a' && (c) <= 'z'? (c) - 32 : (c))
   while (lo < hi) {
      mid= (lo + hi) / 2;
      row= order? order[mid] : mid;
      rec= (const char *) table + row * stride + key_ofs;
      if (type == 2) {
         if (key_len == sizeof(signed char)) CPPPP_ENUM_CMP(signed char)
         else if (key_len == sizeof(short)) CPPPP_ENUM_CMP(short)
         else if (key_len == sizeof(int)) CPPPP_ENUM_CMP(int)
         else if (key_len == sizeof(long)) CPPPP_ENUM_CMP(long)
         else CPPPP_ENUM_CMP(long long)
      } else if (type == 3) {
         if (key_len == sizeof(unsigned char)) CPPPP_ENUM_CMP(unsigned char)
         else if (key_len == sizeof(unsigned short)) CPPPP_ENUM_CMP(unsigned short)
         else if (key_len == sizeof(unsigned)) CPPPP_ENUM_CMP(unsigned)
         else if (key_len == sizeof(unsigned long)) CPPPP_ENUM_CMP(unsigned long)
         else CPPPP_ENUM_CMP(unsigned long long)
      } else {
         name= *(const char * const *) rec + skip;
         for (pos= 0, cmp= 0; !cmp && pos < key_len; pos++)
            cmp= !name[pos]? 1
               : type? CPPPP_ENUM_UPPER((unsigned char) str[pos]) - CPPPP_ENUM_UPPER((unsigned char) name[pos])
               : (unsigned char) str[pos] - (unsigned char) name[pos];
         if (!cmp && name[key_len])
            cmp= -1;
      }
      if (cmp < 0)
         hi= mid;
      else if (cmp > 0)
         lo= mid + 1;
      else
         return (int) row;
   }
   #undef CPPPP_ENUM_CMP
   #undef CPPPP_ENUM_UPPER
   return -1;
}
@end
C
);

$code= enum_api(bsearch_enum(helper_section => 'enum_helpers', prefix => 'THING_', values => [qw( A B C )]),
   output => $output);
generated_c_ok('bsearch, values in order of name',
   code => $code,
   files => helpers(),
   expect => <<'C',
@body
#define THING_A 0
#define THING_B 1
#define THING_C 2
@end
@body
const struct { const char *name; const int value; }
   thing_value_table[] = {
      { "THING_A", THING_A },
      { "THING_B", THING_B },
      { "THING_C", THING_C }
   };
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

const char * thing_name(int value) {
@body
   int row= cpppp_enum_find(thing_value_table, sizeof thing_value_table[0], 3, NULL,
      (const char *) &thing_value_table[0].value - (const char *) &thing_value_table[0],
      &value, sizeof value, 2 /* signed integer */);
   return row < 0? NULL : thing_value_table[row].name;
@end
}

bool thing_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= cpppp_enum_find(thing_value_table, sizeof thing_value_table[0], 3, NULL, 0, str, len, 0 /* name */);
   if (test_el >= 0 && value_out) *value_out= thing_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(thing_parse("THING_B", 7, &v) && v == 1);
   CHECK(!thing_parse("THING_D", 7, &v));
   CHECK(strcmp(thing_name(2), "THING_C") == 0);
   CHECK(thing_name(3) == NULL);
C
);

# Values which can't be compared at generation time
$code= enum_api(bsearch_enum(helper_section => 'enum_helpers', values => [ [ FLAG_A => 'FOO' ], [ FLAG_B => 'BAR|1' ] ]),
   output => $output);
generated_c_ok('bsearch, unknown value expressions',
   code => $code,
   files => helpers(),
   head => $TestGeneratedC::default_head . "#define FOO 8\n#define BAR 2\n",
   expect => <<'C',
@body
#define FLAG_A FOO
#define FLAG_B BAR|1
@end
@body
const struct { const char *name; const int value; }
   flag_value_table[] = {
      { "FLAG_A", FLAG_A },
      { "FLAG_B", FLAG_B }
   };
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

const char * flag_name(int value) {
@body
   switch (value) {
   case FLAG_A: return flag_value_table[0].name;
   case FLAG_B: return flag_value_table[1].name;
   default: return NULL;
   }
@end
}

bool flag_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= cpppp_enum_find(flag_value_table, sizeof flag_value_table[0], 2, NULL, 0, str, len, 0 /* name */);
   if (test_el >= 0 && value_out) *value_out= flag_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(flag_parse("FLAG_B", 6, &v) && v == 3);
   CHECK(strcmp(flag_name(8), "FLAG_A") == 0);
   CHECK(flag_name(2) == NULL);
C
);

# Other integer types use the shared function too
$code= enum_api(bsearch_enum(helper_section => 'enum_helpers', type => 'long',
      values => [ [ BIG_B => 70 ], [ BIG_A => 3 ], [ BIG_C => 3 ] ]),
   output => $output);
generated_c_ok('bsearch, type long',
   code => $code,
   files => helpers(),
   expect => <<'C',
@body
#define BIG_B 70
#define BIG_A 3
#define BIG_C 3
@end
@body
const struct { const char *name; const long value; }
   big_value_table[] = {
      { "BIG_A", BIG_A },
      { "BIG_B", BIG_B },
      { "BIG_C", BIG_C }
   };
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

const char * big_name(long value) {
@body
   int row= cpppp_enum_find(big_value_table, sizeof big_value_table[0], 2, NULL,
      (const char *) &big_value_table[0].value - (const char *) &big_value_table[0],
      &value, sizeof value, 2 /* signed integer */);
   return row < 0? NULL : big_value_table[row].name;
@end
}

bool big_parse(const char *str, size_t len, long *value_out) {
@body
   int test_el= cpppp_enum_find(big_value_table, sizeof big_value_table[0], 3, NULL, 0, str, len, 0 /* name */);
   if (test_el >= 0 && value_out) *value_out= big_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   long v= -1;
   CHECK(big_parse("BIG_B", 5, &v) && v == 70);
   CHECK(big_parse("BIG_C", 5, &v) && v == 3);
   CHECK(strcmp(big_name(3), "BIG_A") == 0);
   CHECK(strcmp(big_name(70), "BIG_B") == 0);
   CHECK(big_name(4) == NULL);
C
);

# The shared function reads integers by size and signedness.  These values
# would be in a different order if read as signed char.
$code= enum_api(bsearch_enum(helper_section => 'enum_helpers', type => 'unsigned char',
      values => [ [ LVL_HI => 200 ], [ LVL_LO => 3 ], [ LVL_MID => 130 ] ]),
   output => $output);
generated_c_ok('bsearch, unsigned char',
   code => $code,
   files => helpers(),
   expect => <<'C',
@body
#define LVL_HI  200
#define LVL_LO  3
#define LVL_MID 130
@end
@body
const struct { const char *name; const unsigned char value; }
   lvl_value_table[] = {
      { "LVL_HI",  LVL_HI },
      { "LVL_LO",  LVL_LO },
      { "LVL_MID", LVL_MID }
   };
@end
@body
const unsigned short lvl_by_value[] = {
   1, 2, 0
};
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

const char * lvl_name(unsigned char value) {
@body
   int row= cpppp_enum_find(lvl_value_table, sizeof lvl_value_table[0], 3, lvl_by_value,
      (const char *) &lvl_value_table[0].value - (const char *) &lvl_value_table[0],
      &value, sizeof value, 3 /* unsigned integer */);
   return row < 0? NULL : lvl_value_table[row].name;
@end
}

bool lvl_parse(const char *str, size_t len, unsigned char *value_out) {
@body
   int test_el= cpppp_enum_find(lvl_value_table, sizeof lvl_value_table[0], 3, NULL, 0, str, len, 0 /* name */);
   if (test_el >= 0 && value_out) *value_out= lvl_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   unsigned char v= 0;
   CHECK(lvl_parse("LVL_MID", 7, &v) && v == 130);
   CHECK(strcmp(lvl_name(200), "LVL_HI") == 0);
   CHECK(strcmp(lvl_name(130), "LVL_MID") == 0);
   CHECK(strcmp(lvl_name(3), "LVL_LO") == 0);
   CHECK(lvl_name(131) == NULL);
C
);

# A type that isn't known to be an integer gets its own loop
$code= enum_api(bsearch_enum(helper_section => 'enum_helpers', type => 'my_num_t',
      values => [ [ NUM_B => 70 ], [ NUM_A => 3 ] ]),
   output => $output);
generated_c_ok('bsearch, unknown type',
   code => $code,
   files => helpers(),
   head => $TestGeneratedC::default_head . "typedef long my_num_t;\n",
   expect => <<'C',
@body
#define NUM_B 70
#define NUM_A 3
@end
@body
const struct { const char *name; const my_num_t value; }
   num_value_table[] = {
      { "NUM_A", NUM_A },
      { "NUM_B", NUM_B }
   };
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

const char * num_name(my_num_t value) {
@body
   size_t lo= 0, hi= 2, mid;
   while (lo < hi) {
      mid= (lo + hi) / 2;
      if (value < num_value_table[mid].value)
         hi= mid;
      else if (value > num_value_table[mid].value)
         lo= mid + 1;
      else
         return num_value_table[mid].name;
   }
   return NULL;
@end
}

bool num_parse(const char *str, size_t len, my_num_t *value_out) {
@body
   int test_el= cpppp_enum_find(num_value_table, sizeof num_value_table[0], 2, NULL, 0, str, len, 0 /* name */);
   if (test_el >= 0 && value_out) *value_out= num_value_table[test_el].value;
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   my_num_t v= -1;
   CHECK(num_parse("NUM_B", 5, &v) && v == 70);
   CHECK(strcmp(num_name(3), "NUM_A") == 0);
   CHECK(strcmp(num_name(70), "NUM_B") == 0);
   CHECK(num_name(4) == NULL);
C
);

is( scalar(()= $output->get('enum_helpers') =~ /^int cpppp_enum_find\(/mg), 1,
   'one definition in helper section after several enums' );

subtest options => sub {
   my $e= bsearch_enum(values => [qw( T_b T_C T_a )]);
   unlike( $e->generate_static_tables, qr/by_name/, 'no caseless index unless requested' );
   like( $e->generate_lookup_by_name, qr/, 3, NULL, 0, str, len, 0 \/\* name \*\/\);/, 'lookup without index' );
   $e->caseless(1);
   like( $e->generate_static_tables, qr/t_by_name_caseless/, 'caseless attribute' );
   like( $e->generate_lookup_by_name, qr/, 3, t_by_name_caseless, 0, str, len, 1 \/\* name, ignoring case \*\/\);/, 'lookup with index' );

   is( [ split /\n/, bsearch_enum(values => [qw( T_b T_C T_a )])->generate_lookup_by_name(
            return => 0, str_ptr => 's', len_var => 'n', idx_var => 'i', value_var => 'v') ],
      [ 'int i= cpppp_enum_find(t_value_table, sizeof t_value_table[0], 3, NULL, 0, s, n, 0 /* name */);',
        'if (i >= 0) v= t_value_table[i].value;',
      ],
      'inline lookup with named variables' );

   # No index by value when that lookup is disabled
   $e= bsearch_enum(lookup_by_value => 0, values => [ [ T_b => 5 ], [ T_a => 9 ] ]);
   unlike( $e->generate_static_tables, qr/by_value/, 'no value index without lookup_by_value' );
   like( dies { $e->generate_lookup_by_value }, qr/disabled/, 'generate_lookup_by_value dies' );
   like( bsearch_enum(values => [ [ T_b => 5 ], [ T_a => 9 ] ])->generate_static_tables, qr/by_value/,
      'value index by default' );

   like( dies { CodeGen::Cpppp::Enum->new(algorithm => 'quantum', values => ['A'])->generate_lookup_by_name },
      qr/algorithm/i, 'unknown algorithm' );
   like( dies { bsearch_enum(values => ['A'], helper_section => 'private')->generate_static_tables },
      qr/requires being called from a template/, 'helper_section outside of a template' );
};

# Generate each variation of the lookup functions using every algorithm, and
# then have the C program verify that they give identical answers for a list
# of strings and values.
subtest compare_to_switch => sub {
   skip_all "No C compiler" unless $cc;
   my @enums= (
      {  name => 'sorted',   values => [qw( COLOR_BLUE COLOR_GREEN COLOR_RED )] },
      {  name => 'unsorted', prefix => 'MODE_',
         values => [ [ OFF => 0 ], 'ON', [ AUTO => 10 ], 'MANUAL', [ DEFAULT => 10 ], [ A => -5 ],
            [ AUTOMATIC => 99 ], [ A_B => 50 ], [ AB => 51 ] ] },
      {  name => 'mixed',    values => [qw( Shape_b Shape_C Shape_a Shape_Circle Shape_Circles shape_d Shape__e Shape_0 )] },
      {  name => 'based',    values => [ [ ERR_Z => 'ERR_BASE+7' ], [ ERR_A => 'ERR_BASE+2' ], 'ERR_M' ],
         defs => "#define ERR_BASE 1000\n" },
      {  name => 'longtype', type => 'long', values => [ [ BIG_B => 70 ], [ BIG_A => 3 ], [ BIG_C => 3 ] ] },
      {  name => 'single',   values => [qw( ONLY_ONE )] },
   );
   my @variations= ( {}, { caseless => 1 }, { prefixless => 1 }, { caseless => 1, prefixless => 1 } );
   local our (@probe_str, @units);
   for my $spec (@enums) {
      my %attrs= %$spec;
      my $name= delete $attrs{name};
      my $defs= delete $attrs{defs} // '';
      # Separate objects, because the algorithm determines the order of the table
      my %enum= map +( $_ => CodeGen::Cpppp::Enum->new(%attrs, algorithm => $_,
            value_table_var => "${name}_${_}_table", symbol_prefix => "${name}_") ),
         qw( switch bsearch );
      # The hash table depends on the options, so there is one enum per variation
      my @hash_enum= map CodeGen::Cpppp::Enum->new(%attrs, algorithm => 'hashtable', %{$variations[$_]},
            value_table_var => "${name}_hashtable${_}_table", symbol_prefix => "${name}_h${_}_"),
         0..$#variations;
      my $type= $enum{switch}->type;
      my @fn;
      for my $v (0..$#variations) {
         push @fn, map +{
               name => "${name}_parse_${_}_$v",
               code => $enum{$_}->generate_lookup_by_name($variations[$v]->%*),
            }, qw( switch bsearch );
         push @fn, {
            name => "${name}_parse_hashtable_$v",
            code => $hash_enum[$v]->generate_lookup_by_name,
         };
      }
      push @units, {
         name => $name,
         type => $type,
         defs => $defs . $enum{switch}->generate_declaration,
         # 'caseless' is given so that the caseless index gets generated
         tables => join("\n", $enum{switch}->generate_static_tables,
            $enum{bsearch}->generate_static_tables(caseless => 1),
            map $_->generate_static_tables, @hash_enum),
         parse => \@fn,
         by_value => { map +( $_ => $enum{$_}->generate_lookup_by_value ), qw( switch bsearch ) },
         variations => scalar @variations,
      };
      # Probe with every name, with and without prefix, with case changes, and
      # with a character added, removed, or changed.
      for my $n (map @$_[0,1], $enum{switch}->_names) {
         push @probe_str, $n, lc $n, uc $n, ucfirst lc $n, $n.'_', $n.'S', substr($n, 0, -1),
            substr($n, 1), ($n =~ s/.$/~/r), ($n =~ s/^./ /r), ($n =~ s/_/-/r);
      }
   }
   push @probe_str, '', '_', 'A', 'a', 'Z', 'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz';
   { my %seen; @probe_str= grep !$seen{$_}++, @probe_str; }

   my $class= create_template(<<'C', __FILE__, __LINE__+1);
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <ctype.h>
#include <stdio.h>

static const char *probes[]= {
## for (@main::probe_str) {
  "$_",
## }
  NULL
};
static int fail= 0;

## for my $unit (@main::units) {
##   my ($name, $type)= @{$unit}{'name','type'};
${{ $unit->{defs} }}
${{ $unit->{tables} }}

##   for my $fn (@{ $unit->{parse} }) {
static bool $fn->{name}(const char *str, size_t len, $type *value_out) {
  ${{ $fn->{code} }}
}

##   }
##   for (qw( switch bsearch )) {
static const char *${name}_name_$_($type value) {
  ${{ $unit->{by_value}{$_} }}
}

##   }
static void check_$name() {
  const char **p, *n1, *n2;
  int value, n_found= 0, n_named= 0;
  char buf[100];
##   for my $v (0 .. $unit->{variations}-1) {
  for (p= probes; *p; p++) {
    $type v1= -12345, v2= -12345, v3= -12345;
    size_t len= strlen(*p);
    bool found1= ${name}_parse_switch_$v(*p, len, &v1);
    bool found2= ${name}_parse_bsearch_$v(*p, len, &v2);
    bool found3= ${name}_parse_hashtable_$v(*p, len, &v3);
    if (found1 != found2 || v1 != v2 || found1 != found3 || v1 != v3) {
      printf("FAIL: $name variation $v '%s': switch=%d,%d bsearch=%d,%d hashtable=%d,%d\n",
        *p, (int)found1, (int)v1, (int)found2, (int)v2, (int)found3, (int)v3);
      fail= 1;
    }
    if (found1) n_found++;
    /* same string followed by other characters, to verify the length is respected */
    memset(buf, 'x', sizeof buf);
    memcpy(buf, *p, len);
    if (found2 != ${name}_parse_bsearch_$v(buf, len, &v2) || v1 != v2
        || found3 != ${name}_parse_hashtable_$v(buf, len, &v3) || v1 != v3) {
      printf("FAIL: $name variation $v '%s' unterminated\n", *p);
      fail= 1;
    }
  }
##   }
  for (value= -100; value < 1100; value++) {
    n1= ${name}_name_switch(value);
    n2= ${name}_name_bsearch(value);
    if ((n1 == NULL) != (n2 == NULL) || (n1 && strcmp(n1, n2) != 0)) {
      printf("FAIL: $name value %d: switch=%s bsearch=%s\n", value, n1? n1 : "NULL", n2? n2 : "NULL");
      fail= 1;
    }
    if (n1) n_named++;
  }
  printf("$name: %d strings matched, %d values named\n", n_found, n_named);
}

## }
int main() {
## for my $unit (@main::units) {
  check_$unit->{name}();
## }
  if (!fail) printf("PASS\n");
  return fail;
}
C
   my $c_code= $class->new->output->get;
   my $out= compile_and_run('test.c' => $c_code);
   note $out;
   like( $out, qr/^PASS$/m, 'switch, bsearch, and hashtable agree' ) or diag $out;
   # make sure the test tested something
   like( $out, qr/^$_->{name}: [1-9]\d* strings matched, [1-9]\d* values named$/m, "$_->{name} had matches" )
      for @enums;
};

# In a template, the helper section of the template's output is used.
subtest helper_section_in_template => sub {
   my $class= create_template(<<'C', __FILE__, __LINE__+1);
## use CodeGen::Cpppp::Enum;
## $self->output->declare_sections('enum_helpers');
## my @enums= map CodeGen::Cpppp::Enum->new(algorithm => 'bsearch',
##       helper_section => 'enum_helpers', values => $_),
##    [qw( FRUIT_PEAR FRUIT_APPLE FRUIT_FIG )], [qw( TREE_OAK TREE_ELM )];
## for my $enum (@enums) {
##    my $sym= $enum->symbol_prefix;
${{ $enum->generate_declaration }}
${{ $enum->generate_static_tables }}

static bool ${sym}parse(const char *str, size_t len, int *value_out) {
  ${{ $enum->generate_lookup_by_name(caseless => 1, prefixless => 1) }}
}
static const char *${sym}name(int value) {
  ${{ $enum->generate_lookup_by_value }}
}

## }
C
   my $out= CodeGen::Cpppp->new->new_template($class)->output;
   my $helpers= $out->get('enum_helpers');
   is( scalar(()= $helpers =~ /^int cpppp_enum_find\(/mg), 1, 'one definition in helper section' );
   generated_c_ok('private section',
      code => $out->get('private'),
      files => { 'helpers.c' => $helpers },
      expect => <<'C',
@body
#define FRUIT_PEAR  0
#define FRUIT_APPLE 1
#define FRUIT_FIG   2
@end
@body
const struct { const char *name; const int value; }
  fruit_value_table[] = {
    { "FRUIT_APPLE", FRUIT_APPLE },
    { "FRUIT_FIG",   FRUIT_FIG },
    { "FRUIT_PEAR",  FRUIT_PEAR }
  };
@end
@body
const unsigned short fruit_by_value[] = {
  2, 0, 1
};
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

static bool fruit_parse(const char *str, size_t len, int *value_out) {
@body
  int test_el= cpppp_enum_find(fruit_value_table, sizeof fruit_value_table[0], 3, NULL, 0, str, len, 1 /* name, ignoring case */);
  if (test_el < 0)
    test_el= cpppp_enum_find(fruit_value_table, sizeof fruit_value_table[0], 3, NULL, 0, str, len, (6 << 8) | 1 /* name after prefix, ignoring case */);
  if (test_el >= 0 && value_out) *value_out= fruit_value_table[test_el].value;
  return test_el >= 0;
@end
}
static const char *fruit_name(int value) {
@body
  int row= cpppp_enum_find(fruit_value_table, sizeof fruit_value_table[0], 3, fruit_by_value,
    (const char *) &fruit_value_table[0].value - (const char *) &fruit_value_table[0],
    &value, sizeof value, 2 /* signed integer */);
  return row < 0? NULL : fruit_value_table[row].name;
@end
}

@body
#define TREE_OAK 0
#define TREE_ELM 1
@end
@body
const struct { const char *name; const int value; }
  tree_value_table[] = {
    { "TREE_ELM", TREE_ELM },
    { "TREE_OAK", TREE_OAK }
  };
@end
@body
const unsigned short tree_by_value[] = {
  1, 0
};
@end
#ifndef CPPPP_ENUM_FIND
#define CPPPP_ENUM_FIND
#include <stddef.h>
@body
extern int cpppp_enum_find(const void *table, size_t stride, size_t count,
      const unsigned short *order, size_t key_ofs,
      const void *key, size_t key_len, int key_type);
@end
#endif

static bool tree_parse(const char *str, size_t len, int *value_out) {
@body
  int test_el= cpppp_enum_find(tree_value_table, sizeof tree_value_table[0], 2, NULL, 0, str, len, 1 /* name, ignoring case */);
  if (test_el < 0)
    test_el= cpppp_enum_find(tree_value_table, sizeof tree_value_table[0], 2, NULL, 0, str, len, (5 << 8) | 1 /* name after prefix, ignoring case */);
  if (test_el >= 0 && value_out) *value_out= tree_value_table[test_el].value;
  return test_el >= 0;
@end
}
static const char *tree_name(int value) {
@body
  int row= cpppp_enum_find(tree_value_table, sizeof tree_value_table[0], 2, tree_by_value,
    (const char *) &tree_value_table[0].value - (const char *) &tree_value_table[0],
    &value, sizeof value, 2 /* signed integer */);
  return row < 0? NULL : tree_value_table[row].name;
@end
}

C
      checks => <<'C',
   int f= -1, t= -1;
   CHECK(fruit_parse("apple", 5, &f) && f == FRUIT_APPLE);
   CHECK(fruit_parse("Fruit_Fig", 9, &f) && f == FRUIT_FIG);
   CHECK(tree_parse("Tree_Elm", 8, &t) && t == TREE_ELM);
   CHECK(!tree_parse("ash", 3, &t));
   CHECK(strcmp(fruit_name(FRUIT_FIG), "FRUIT_FIG") == 0);
   CHECK(strcmp(tree_name(TREE_OAK), "TREE_OAK") == 0);
   CHECK(tree_name(2) == NULL);
C
   );
};

# By default in a template, the helpers are written once to private_decl
subtest helpers_in_private_decl => sub {
   my $class= create_template(<<'C', __FILE__, __LINE__+1);
## use CodeGen::Cpppp::Enum;
## my @enums= (
##    CodeGen::Cpppp::Enum->new(algorithm => 'bsearch', values => [qw( FRUIT_PEAR FRUIT_APPLE FRUIT_FIG )]),
##    CodeGen::Cpppp::Enum->new(algorithm => 'bsearch', values => [qw( TREE_OAK TREE_ELM )]),
##    CodeGen::Cpppp::Enum->new(algorithm => 'hashtable', values => [qw( ROCK_SLATE ROCK_FLINT )]),
## );
## for my $enum (@enums) {
##    my $sym= $enum->symbol_prefix;
${{ $enum->generate_declaration }}
${{ $enum->generate_static_tables }}

static bool ${sym}parse(const char *str, size_t len, int *value_out) {
  ${{ $enum->generate_lookup_by_name }}
}

## }
C
   my $out= CodeGen::Cpppp->new->new_template($class)->output;
   my $decl= $out->get('private_decl');
   is( scalar(()= $decl =~ /^static int cpppp_enum_find\(/mg), 1, 'one bsearch helper in private_decl' );
   is( scalar(()= $decl =~ /^static int cpppp_enum_hash_find\(/mg), 1, 'one hashtable helper in private_decl' );
   like( $decl, qr/^  size_t lo= 0,/m, "helper uses the template's indent" );
   generated_c_ok('private section with helpers in private_decl',
      code => $out->get('private'),
      head => $TestGeneratedC::default_head . $decl,
      expect => <<'C',
@body
#define FRUIT_PEAR  0
#define FRUIT_APPLE 1
#define FRUIT_FIG   2
@end
@body
const struct { const char *name; const int value; }
  fruit_value_table[] = {
    { "FRUIT_APPLE", FRUIT_APPLE },
    { "FRUIT_FIG",   FRUIT_FIG },
    { "FRUIT_PEAR",  FRUIT_PEAR }
  };
@end
@body
const unsigned short fruit_by_value[] = {
  2, 0, 1
};
@end

static bool fruit_parse(const char *str, size_t len, int *value_out) {
@body
  int test_el= cpppp_enum_find(fruit_value_table, sizeof fruit_value_table[0], 3, NULL, 0, str, len, 0 /* name */);
  if (test_el >= 0 && value_out) *value_out= fruit_value_table[test_el].value;
  return test_el >= 0;
@end
}

@body
#define TREE_OAK 0
#define TREE_ELM 1
@end
@body
const struct { const char *name; const int value; }
  tree_value_table[] = {
    { "TREE_ELM", TREE_ELM },
    { "TREE_OAK", TREE_OAK }
  };
@end
@body
const unsigned short tree_by_value[] = {
  1, 0
};
@end

static bool tree_parse(const char *str, size_t len, int *value_out) {
@body
  int test_el= cpppp_enum_find(tree_value_table, sizeof tree_value_table[0], 2, NULL, 0, str, len, 0 /* name */);
  if (test_el >= 0 && value_out) *value_out= tree_value_table[test_el].value;
  return test_el >= 0;
@end
}

@body
#define ROCK_SLATE 0
#define ROCK_FLINT 1
@end
@body
const struct { const char *name; const int value; }
  rock_value_table[] = {
    { "ROCK_SLATE", ROCK_SLATE },
    { "ROCK_FLINT", ROCK_FLINT }
  };
@end
@body
const unsigned short rock_name_hash[] = {
  31, 0, 1, 0, 1, 0
};
@end

static bool rock_parse(const char *str, size_t len, int *value_out) {
@body
  int test_el= cpppp_enum_hash_find(rock_value_table, sizeof rock_value_table[0], 2, rock_name_hash, str, len, 0 /* name */);
  if (test_el >= 0 && value_out) *value_out= rock_value_table[test_el].value;
  return test_el >= 0;
@end
}

C
      checks => <<'C',
   int v= -1;
   CHECK(fruit_parse("FRUIT_APPLE", 11, &v) && v == FRUIT_APPLE);
   CHECK(tree_parse("TREE_ELM", 8, &v) && v == TREE_ELM);
   CHECK(rock_parse("ROCK_FLINT", 10, &v) && v == ROCK_FLINT);
   CHECK(!rock_parse("ROCK_SLAT", 9, &v));
C
   );
   is( $out->get, $out->get('public','protected','private_decl','private'), 'private_decl comes before private' );

   # Asking for no section puts the helper back with the tables
   my $inline= create_template(<<'C', __FILE__, __LINE__+1);
## use CodeGen::Cpppp::Enum;
## my $enum= CodeGen::Cpppp::Enum->new(algorithm => 'bsearch', helper_section => undef, values => [qw( A_X A_Y )]);
${{ $enum->generate_static_tables }}
C
   $out= CodeGen::Cpppp->new->new_template($inline)->output;
   is( $out->get('private_decl'), '', 'nothing in private_decl' );
   like( $out->get('private'), qr/^static int cpppp_enum_find\(/m, 'helper is with the tables' );
};

done_testing;
