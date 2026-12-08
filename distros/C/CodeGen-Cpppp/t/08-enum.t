#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use TestGeneratedC;
use v5.20;

use CodeGen::Cpppp::Enum;

subtest values_init => sub {
   my $e= CodeGen::Cpppp::Enum->new(values => [qw(
      One
      Two
      Three
   )]);
   is( [$e->values],
      [
         [ One => 0 ],
         [ Two => 1 ],
         [ Three => 2 ],
      ],
      'Start at 0'
   );
   $e->values([ One => 1 ], 'Two', 'Three');
   is( [$e->values],
      [
         [ One => 1 ],
         [ Two => 2 ],
         [ Three => 3 ],
      ],
      'Start from 1'
   );
   $e->values('Zero','One',[ Four => 4 ],'Five');
   is( [$e->values],
      [
         [ Zero => 0 ],
         [ One => 1 ],
         [ Four => 4 ],
         [ Five => 5 ],
      ],
      'Reset middle of list'
   );
};

subtest increment_expressions => sub {
   my $e= CodeGen::Cpppp::Enum->new;
   $e->values([
      A => '((65 + 0))',
      qw( B C )
   ]);
   is( [$e->values],
      [
         [ A => '((65 + 0))' ],
         [ B => '((65 + 1))' ],
         [ C => '((65 + 2))' ],
      ],
      'Simple addition in parens'
   );
   $e->values([
      A => 'X -  2',
      qw( B C D )
   ]);
   is( [$e->values],
      [
         [ A => 'X -  2' ],
         [ B => 'X + -1' ],
         [ C => 'X +  0' ],
         [ D => 'X +  1' ],
      ],
      'Increment from subtraction'
   );
};

# Each of these generates the declarations, tables, and a pair of functions
# for one enum.  See TestGeneratedC for the meaning of 'body' and 'wrapper'.

generated_c_ok('switch',
   code => enum_api(CodeGen::Cpppp::Enum->new(prefix => 'THING_', values => [qw( A B C XX )])),
   expect => <<'C',
@body
#define THING_A  0
#define THING_B  1
#define THING_C  2
#define THING_XX 3
@end
@body
const struct { const char *name; const int value; }
   thing_value_table[] = {
      { "THING_A",  THING_A },
      { "THING_B",  THING_B },
      { "THING_C",  THING_C },
      { "THING_XX", THING_XX }
   };
@end

const char * thing_name(int value) {
@body
   switch (value) {
   case THING_A:  return thing_value_table[0].name;
   case THING_B:  return thing_value_table[1].name;
   case THING_C:  return thing_value_table[2].name;
   case THING_XX: return thing_value_table[3].name;
   default: return NULL;
   }
@end
}

bool thing_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= 0;
   switch (len) {
   case 7: {
      if (str[6] < 'B') {
         test_el= 0;
      } else if (str[6] < 'C') {
         test_el= 1;
      } else {
         test_el= 2;
      }
   } if (0)
   case 8: {
      test_el= 3;
   }
      if (memcmp(str, thing_value_table[test_el].name, len) == 0) {
         if (value_out) *value_out= thing_value_table[test_el].value;
      } else
   default:
      test_el= -1;
   }
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(thing_parse("THING_A", 7, &v) && v == THING_A);
   CHECK(thing_parse("THING_B", 7, &v) && v == THING_B);
   CHECK(thing_parse("THING_C", 7, &v) && v == THING_C);
   CHECK(thing_parse("THING_XX", 8, &v) && v == THING_XX);
   CHECK(thing_parse("THING_XX", 8, NULL));
   /* strings are delimited by length, not NUL */
   CHECK(thing_parse("THING_XXX", 8, &v) && v == THING_XX);
   CHECK(!thing_parse("THING_XX", 7, &v));
   CHECK(!thing_parse("THING_D", 7, &v));
   CHECK(!thing_parse("THING_", 6, &v));
   CHECK(!thing_parse("thing_a", 7, &v));
   CHECK(!thing_parse("A", 1, &v));
   CHECK(!thing_parse("", 0, &v));
   CHECK(strcmp(thing_name(THING_A), "THING_A") == 0);
   CHECK(strcmp(thing_name(3), "THING_XX") == 0);
   CHECK(thing_name(4) == NULL);
   CHECK(thing_name(-1) == NULL);
C
);

generated_c_ok('caseless, uppercase names',
   code => enum_api(CodeGen::Cpppp::Enum->new(prefix => 'THING_', values => [qw( A B XX )]), caseless => 1),
   expect => <<'C',
@body
#define THING_A  0
#define THING_B  1
#define THING_XX 2
@end
@body
const struct { const char *name; const int value; }
   thing_value_table[] = {
      { "THING_A",  THING_A },
      { "THING_B",  THING_B },
      { "THING_XX", THING_XX }
   };
@end

const char * thing_name(int value) {
@body
   switch (value) {
   case THING_A:  return thing_value_table[0].name;
   case THING_B:  return thing_value_table[1].name;
   case THING_XX: return thing_value_table[2].name;
   default: return NULL;
   }
@end
}

bool thing_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= 0;
   char test_el_buf[8];
   size_t test_el_pos;
   for (test_el_pos= 0; test_el_pos < len && test_el_pos < 8; test_el_pos++)
      test_el_buf[test_el_pos]= ((unsigned char)(str[test_el_pos] - 'a') < 26? str[test_el_pos] - 32 : str[test_el_pos]);
   switch (len) {
   case 7: {
      if (test_el_buf[6] < 'B') {
         test_el= 0;
      } else {
         test_el= 1;
      }
   } if (0)
   case 8: {
      test_el= 2;
   }
      if (memcmp(test_el_buf, thing_value_table[test_el].name, len) == 0) {
         if (value_out) *value_out= thing_value_table[test_el].value;
      } else
   default:
      test_el= -1;
   }
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(thing_parse("THING_A", 7, &v) && v == THING_A);
   CHECK(thing_parse("thing_b", 7, &v) && v == THING_B);
   CHECK(thing_parse("Thing_xX", 8, &v) && v == THING_XX);
   CHECK(thing_parse("thing_xxx", 8, &v) && v == THING_XX);
   CHECK(!thing_parse("thing_c", 7, &v));
   CHECK(!thing_parse("thing_xxx", 9, &v));
   CHECK(!thing_parse("a string much longer than any name", 34, &v));
   CHECK(!thing_parse("", 0, &v));
C
);

generated_c_ok('caseless, lowercase names',
   code => enum_api(CodeGen::Cpppp::Enum->new(values => [qw( thing_a thing_b )]), caseless => 1),
   expect => <<'C',
@body
#define thing_a 0
#define thing_b 1
@end
@body
const struct { const char *name; const int value; }
   thing_value_table[] = {
      { "thing_a", thing_a },
      { "thing_b", thing_b }
   };
@end

const char * thing_name(int value) {
@body
   switch (value) {
   case thing_a: return thing_value_table[0].name;
   case thing_b: return thing_value_table[1].name;
   default: return NULL;
   }
@end
}

bool thing_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= 0;
   char test_el_buf[7];
   size_t test_el_pos;
   for (test_el_pos= 0; test_el_pos < len && test_el_pos < 7; test_el_pos++)
      test_el_buf[test_el_pos]= ((unsigned char)(str[test_el_pos] - 'A') < 26? str[test_el_pos] + 32 : str[test_el_pos]);
   switch (len) {
   case 7: {
      if (test_el_buf[6] < 'b') {
         test_el= 0;
      } else {
         test_el= 1;
      }
   }
      if (memcmp(test_el_buf, thing_value_table[test_el].name, len) == 0) {
         if (value_out) *value_out= thing_value_table[test_el].value;
      } else
   default:
      test_el= -1;
   }
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(thing_parse("thing_a", 7, &v) && v == thing_a);
   CHECK(thing_parse("THING_B", 7, &v) && v == thing_b);
   CHECK(!thing_parse("thing_c", 7, &v));
   CHECK(!thing_parse("thing_aa", 8, &v));
C
);

# The table can't be compared with memcmp when its names are of mixed case
generated_c_ok('caseless, mixed case names',
   code => enum_api(CodeGen::Cpppp::Enum->new(values => [qw( Thing_A Thing_B Thing_Xx )]), caseless => 1),
   expect => <<'C',
@body
#define Thing_A  0
#define Thing_B  1
#define Thing_Xx 2
@end
@body
const struct { const char *name; const int value; }
   thing_value_table[] = {
      { "Thing_A",  Thing_A },
      { "Thing_B",  Thing_B },
      { "Thing_Xx", Thing_Xx }
   };
@end

const char * thing_name(int value) {
@body
   switch (value) {
   case Thing_A:  return thing_value_table[0].name;
   case Thing_B:  return thing_value_table[1].name;
   case Thing_Xx: return thing_value_table[2].name;
   default: return NULL;
   }
@end
}

bool thing_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= 0;
   char test_el_buf[8];
   size_t test_el_pos;
   for (test_el_pos= 0; test_el_pos < len && test_el_pos < 8; test_el_pos++)
      test_el_buf[test_el_pos]= ((unsigned char)(str[test_el_pos] - 'A') < 26? str[test_el_pos] + 32 : str[test_el_pos]);
   switch (len) {
   case 7: {
      if (test_el_buf[6] < 'b') {
         test_el= 0;
      } else {
         test_el= 1;
      }
   } if (0)
   case 8: {
      test_el= 2;
   }
      for (test_el_pos= 0; test_el_pos < len; test_el_pos++) {
         char test_el_ch= (thing_value_table[test_el].name)[test_el_pos];
         if (test_el_buf[test_el_pos] != test_el_ch && (test_el_buf[test_el_pos] != test_el_ch + 32 || (unsigned char)(test_el_ch - 'A') >= 26)) break;
      }
      if (test_el_pos == len) {
         if (value_out) *value_out= thing_value_table[test_el].value;
      } else
   default:
      test_el= -1;
   }
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(thing_parse("Thing_A", 7, &v) && v == Thing_A);
   CHECK(thing_parse("THING_B", 7, &v) && v == Thing_B);
   CHECK(thing_parse("thing_xx", 8, &v) && v == Thing_Xx);
   CHECK(!thing_parse("thing_c", 7, &v));
   CHECK(!thing_parse("thing_xy", 8, &v));
   CHECK(strcmp(thing_name(Thing_Xx), "Thing_Xx") == 0);
C
);

generated_c_ok('prefixless',
   code => enum_api(CodeGen::Cpppp::Enum->new(
         values => [ [ MODE_OFF => 0 ], 'MODE_ON', [ MODE_AUTO => 10 ], 'MODE_MANUAL' ]
      ), prefixless => 1),
   expect => <<'C',
@body
#define MODE_OFF    0
#define MODE_ON     1
#define MODE_AUTO   10
#define MODE_MANUAL 11
@end
@body
const struct { const char *name; const int value; }
   mode_value_table[] = {
      { "MODE_OFF",    MODE_OFF },
      { "MODE_ON",     MODE_ON },
      { "MODE_AUTO",   MODE_AUTO },
      { "MODE_MANUAL", MODE_MANUAL }
   };
@end

const char * mode_name(int value) {
@body
   switch (value) {
   case MODE_OFF:    return mode_value_table[0].name;
   case MODE_ON:     return mode_value_table[1].name;
   case MODE_AUTO:   return mode_value_table[2].name;
   case MODE_MANUAL: return mode_value_table[3].name;
   default: return NULL;
   }
@end
}

bool mode_parse(const char *str, size_t len, int *value_out) {
@body
   int test_el= 0, test_el_ofs= 0;
   switch (len) {
   case 2: {
      test_el= 1; test_el_ofs= 5;
   } if (0)
   case 3: {
      test_el= 0; test_el_ofs= 5;
   } if (0)
   case 4: {
      test_el= 2; test_el_ofs= 5;
   } if (0)
   case 6: {
      test_el= 3; test_el_ofs= 5;
   } if (0)
   case 7: {
      test_el= 1;
   } if (0)
   case 8: {
      test_el= 0;
   } if (0)
   case 9: {
      test_el= 2;
   } if (0)
   case 11: {
      test_el= 3;
   }
      if (memcmp(str, mode_value_table[test_el].name + test_el_ofs, len) == 0) {
         if (value_out) *value_out= mode_value_table[test_el].value;
      } else
   default:
      test_el= -1;
   }
   return test_el >= 0;
@end
}
C
   checks => <<'C',
   int v= -1;
   CHECK(mode_parse("MODE_OFF", 8, &v) && v == 0);
   CHECK(mode_parse("OFF", 3, &v) && v == 0);
   CHECK(mode_parse("ON", 2, &v) && v == 1);
   CHECK(mode_parse("MODE_AUTO", 9, &v) && v == 10);
   CHECK(mode_parse("MANUAL", 6, &v) && v == 11);
   CHECK(!mode_parse("_OFF", 4, &v));
   CHECK(!mode_parse("MODE_", 5, &v));
   CHECK(!mode_parse("off", 3, &v));
   CHECK(strcmp(mode_name(11), "MODE_MANUAL") == 0);
   CHECK(mode_name(2) == NULL);
C
);

subtest longest_common_prefix => sub {
   my sub lcp { CodeGen::Cpppp::Enum->new(values => [@_])->longest_common_prefix }
   is( lcp(qw( A_B_1 A_B_2 A_B_4 )), 'A_B_' );
   is( lcp(qw( A_B_1 A_C_2 )), 'A_' );
   is( lcp(qw( A_B_1 B_C_2 )), '' );
   is( lcp(qw( AB_1 AC_2 )), '' );
   # Without a prefix attribute, the names are the complete names
   my $e= CodeGen::Cpppp::Enum->new(values => [qw( MY_THING_A MY_THING_B )]);
   is( [ $e->_generate_declaration_macros({}) ],
      [ "#define MY_THING_A 0",
        "#define MY_THING_B 1", ] );
   is( $e->value_table_var, 'my_thing_value_table' );
};

subtest ambiguous_names => sub {
   my $e= CodeGen::Cpppp::Enum->new(values => [ [ Foo => 1 ], [ FOO => 2 ], [ Bar => 3 ] ]);
   ok( eval { $e->generate_lookup_by_name; 1 }, 'case-sensitive is fine' )
      or diag $@;
   like( dies { $e->generate_lookup_by_name(caseless => 1) },
      qr/'FOO'.*ambiguous with 'Foo'/, 'caseless collision with different values' );
   $e->values([ Foo => 1 ], [ FOO => 1 ], [ Bar => 3 ]);
   my $code= $e->generate_lookup_by_name(caseless => 1);
   like( $code, qr/test_el= 0;/, 'alias with same value allowed, first one wins' );
   unlike( $code, qr/test_el= 1;/, 'second alias not in the decision tree' );

   $e= CodeGen::Cpppp::Enum->new(prefix => 'X_', values => [ [ A => 1 ], [ X_A => 2 ] ]);
   # names are X_A and X_X_A; without prefix, A and X_A
   like( dies { $e->generate_lookup_by_name(prefixless => 1) },
      qr/ambiguous/, 'prefixless collision with different values' );
};

done_testing;
