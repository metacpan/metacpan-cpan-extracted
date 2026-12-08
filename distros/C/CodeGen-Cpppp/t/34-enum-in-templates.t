#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use TestGeneratedC;
use v5.20;
use warnings;
use CodeGen::Cpppp;
use CodeGen::Cpppp::Template 'create_template';

# A reusable template around ::Enum.  Constructing it emits the declarations
# to the public section and the tables and functions to the private section.
# The 'parse_inline' method emits a lookup wherever the caller is writing.
our $enum_api= create_template(<<'C', __FILE__, __LINE__+1);
## param @values;
## param $prefix;
## use CodeGen::Cpppp::Enum;
## my $enum= CodeGen::Cpppp::Enum->new(
##    values => \@values, (defined $prefix? (prefix => $prefix) : ())
## );
## my $sym= $enum->symbol_prefix;
## section PUBLIC;
${{ $enum->generate_declaration }}
extern const char * ${sym}name(int value);
extern bool ${sym}parse(const char *str, size_t len, int *value_out);

## section PRIVATE;
${{ $enum->generate_static_tables }}

const char * ${sym}name(int value) {
    ${{ $enum->generate_lookup_by_value }}
}

bool ${sym}parse(const char *str, size_t len, int *value_out) {
    ${{ $enum->generate_lookup_by_name }}
}

## section CALLER;
## sub parse_inline($str, $len, %opts) {
${{ $enum->generate_lookup_by_name(return => 0, str_ptr => $str, len_var => $len, %opts) }}
## }
C

our $main= create_template(<<'C', __FILE__, __LINE__+1);
## section PUBLIC;
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <ctype.h>
#include <stdio.h>
## section CALLER;
## my $color= template($main::enum_api,
##    values => [qw( COLOR_RED COLOR_GREEN COLOR_BLUE COLOR_DARK_BLUE )]);
## my $mode= template($main::enum_api, prefix => 'MODE_',
##    values => [ [ OFF => 0 ], 'ON', [ AUTO => 10 ], 'MANUAL' ]);
## my $shape= template($main::enum_api,
##    values => [qw( Shape_Circle Shape_Square Shape_Tri )]);
int shape_of(const char *s, size_t n) {
  int shape= -1;
  ${{ $shape->parse_inline('s', 'n', value_var => 'shape', caseless => 1, prefixless => 1) }}
  return shape;
}

int configure(const char *color_str, const char *mode_str) {
  int color= -1, mode= -1;
  size_t color_len= strcspn(color_str, ";"), mode_len= strlen(mode_str);
  ${{ $color->parse_inline('color_str', 'color_len', idx_var => 'color_idx',
        value_var => 'color', caseless => 1, prefixless => 1) }}
  if (color_idx < 0)
    return -1;
  if (color != COLOR_RED) {
    ${{ $mode->parse_inline('mode_str', 'mode_len', idx_var => 'mode_idx', value_var => 'mode') }}
    if (mode_idx < 0)
      return -2;
  }
  return color * 100 + mode;
}

C

my $out= CodeGen::Cpppp->new->new_template($main)->output;

generated_c_ok('public section',
   code => $out->get('public'),
   expect => <<'C',
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <ctype.h>
#include <stdio.h>
@body
#define COLOR_RED       0
#define COLOR_GREEN     1
#define COLOR_BLUE      2
#define COLOR_DARK_BLUE 3
@end
extern const char * color_name(int value);
extern bool color_parse(const char *str, size_t len, int *value_out);

@body
#define MODE_OFF    0
#define MODE_ON     1
#define MODE_AUTO   10
#define MODE_MANUAL 11
@end
extern const char * mode_name(int value);
extern bool mode_parse(const char *str, size_t len, int *value_out);

@body
#define Shape_Circle 0
#define Shape_Square 1
#define Shape_Tri    2
@end
extern const char * shape_name(int value);
extern bool shape_parse(const char *str, size_t len, int *value_out);

C
);

# The functions of the enum template use its 4-space indent, and the lookups
# it emits into the functions of the main template use the 2-space indent
# found there.
generated_c_ok('private section',
   code => $out->get('private'),
   head => $out->get('public'),
   expect => <<'C',
@body
const struct { const char *name; const int value; }
    color_value_table[] = {
        { "COLOR_RED",       COLOR_RED },
        { "COLOR_GREEN",     COLOR_GREEN },
        { "COLOR_BLUE",      COLOR_BLUE },
        { "COLOR_DARK_BLUE", COLOR_DARK_BLUE }
    };
@end

const char * color_name(int value) {
@body
    switch (value) {
    case COLOR_RED:       return color_value_table[0].name;
    case COLOR_GREEN:     return color_value_table[1].name;
    case COLOR_BLUE:      return color_value_table[2].name;
    case COLOR_DARK_BLUE: return color_value_table[3].name;
    default: return NULL;
    }
@end
}

bool color_parse(const char *str, size_t len, int *value_out) {
@body
    int test_el= 0;
    switch (len) {
    case 9: {
        test_el= 0;
    } if (0)
    case 10: {
        test_el= 2;
    } if (0)
    case 11: {
        test_el= 1;
    } if (0)
    case 15: {
        test_el= 3;
    }
        if (memcmp(str, color_value_table[test_el].name, len) == 0) {
            if (value_out) *value_out= color_value_table[test_el].value;
        } else
    default:
        test_el= -1;
    }
    return test_el >= 0;
@end
}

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
    int test_el= 0;
    switch (len) {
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
        if (memcmp(str, mode_value_table[test_el].name, len) == 0) {
            if (value_out) *value_out= mode_value_table[test_el].value;
        } else
    default:
        test_el= -1;
    }
    return test_el >= 0;
@end
}

@body
const struct { const char *name; const int value; }
    shape_value_table[] = {
        { "Shape_Circle", Shape_Circle },
        { "Shape_Square", Shape_Square },
        { "Shape_Tri",    Shape_Tri }
    };
@end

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
    int test_el= 0;
    switch (len) {
    case 9: {
        test_el= 2;
    } if (0)
    case 12: {
        if (str[6] < 'S') {
            test_el= 0;
        } else {
            test_el= 1;
        }
    }
        if (memcmp(str, shape_value_table[test_el].name, len) == 0) {
            if (value_out) *value_out= shape_value_table[test_el].value;
        } else
    default:
        test_el= -1;
    }
    return test_el >= 0;
@end
}

int shape_of(const char *s, size_t n) {
@body
  int shape= -1;
  int test_el= 0, test_el_ofs= 0;
  char test_el_buf[12];
  size_t test_el_pos;
  for (test_el_pos= 0; test_el_pos < n && test_el_pos < 12; test_el_pos++)
    test_el_buf[test_el_pos]= ((unsigned char)(s[test_el_pos] - 'A') < 26? s[test_el_pos] + 32 : s[test_el_pos]);
  switch (n) {
  case 3: {
    test_el= 2; test_el_ofs= 6;
  } if (0)
  case 6: {
    if (test_el_buf[0] < 's') {
      test_el= 0; test_el_ofs= 6;
    } else {
      test_el= 1; test_el_ofs= 6;
    }
  } if (0)
  case 9: {
    test_el= 2;
  } if (0)
  case 12: {
    if (test_el_buf[6] < 's') {
      test_el= 0;
    } else {
      test_el= 1;
    }
  }
    for (test_el_pos= 0; test_el_pos < n; test_el_pos++) {
      char test_el_ch= (shape_value_table[test_el].name + test_el_ofs)[test_el_pos];
      if (test_el_buf[test_el_pos] != test_el_ch && (test_el_buf[test_el_pos] != test_el_ch + 32 || (unsigned char)(test_el_ch - 'A') >= 26)) break;
    }
    if (test_el_pos == n) {
      shape= shape_value_table[test_el].value;
    } else
  default:
    test_el= -1;
  }
  return shape;
@end
}

int configure(const char *color_str, const char *mode_str) {
@body
  int color= -1, mode= -1;
  size_t color_len= strcspn(color_str, ";"), mode_len= strlen(mode_str);
  int color_idx= 0, color_idx_ofs= 0;
  char color_idx_buf[15];
  size_t color_idx_pos;
  for (color_idx_pos= 0; color_idx_pos < color_len && color_idx_pos < 15; color_idx_pos++)
    color_idx_buf[color_idx_pos]= ((unsigned char)(color_str[color_idx_pos] - 'a') < 26? color_str[color_idx_pos] - 32 : color_str[color_idx_pos]);
  switch (color_len) {
  case 3: {
    color_idx= 0; color_idx_ofs= 6;
  } if (0)
  case 4: {
    color_idx= 2; color_idx_ofs= 6;
  } if (0)
  case 5: {
    color_idx= 1; color_idx_ofs= 6;
  } if (0)
  case 9: {
    if (color_idx_buf[0] < 'D') {
      color_idx= 0;
    } else {
      color_idx= 3; color_idx_ofs= 6;
    }
  } if (0)
  case 10: {
    color_idx= 2;
  } if (0)
  case 11: {
    color_idx= 1;
  } if (0)
  case 15: {
    color_idx= 3;
  }
    if (memcmp(color_idx_buf, color_value_table[color_idx].name + color_idx_ofs, color_len) == 0) {
      color= color_value_table[color_idx].value;
    } else
  default:
    color_idx= -1;
  }
  if (color_idx < 0)
    return -1;
  if (color != COLOR_RED) {
    int mode_idx= 0;
    switch (mode_len) {
    case 7: {
      mode_idx= 1;
    } if (0)
    case 8: {
      mode_idx= 0;
    } if (0)
    case 9: {
      mode_idx= 2;
    } if (0)
    case 11: {
      mode_idx= 3;
    }
      if (memcmp(mode_str, mode_value_table[mode_idx].name, mode_len) == 0) {
        mode= mode_value_table[mode_idx].value;
      } else
    default:
      mode_idx= -1;
    }
    if (mode_idx < 0)
      return -2;
  }
  return color * 100 + mode;
@end
}

C
   checks => <<'C',
  int v= -1;
  CHECK(color_parse("COLOR_RED", 9, &v) && v == COLOR_RED);
  CHECK(color_parse("COLOR_DARK_BLUE", 15, &v) && v == 3);
  CHECK(color_parse("COLOR_BLUE", 10, NULL));
  CHECK(!color_parse("RED", 3, &v));
  /* strings are delimited by length, not NUL */
  CHECK(color_parse("COLOR_REDxyz", 9, &v) && v == COLOR_RED);
  CHECK(!color_parse("COLOR_RED", 8, &v));
  CHECK(!color_parse("COLOR_REX", 9, &v));
  CHECK(!color_parse("", 0, &v));
  CHECK(strcmp(color_name(COLOR_GREEN), "COLOR_GREEN") == 0);
  CHECK(color_name(99) == NULL);
  CHECK(mode_parse("MODE_AUTO", 9, &v) && v == 10);
  CHECK(strcmp(mode_name(11), "MODE_MANUAL") == 0);
  CHECK(configure("dark_blue", "MODE_ON") == 301);
  CHECK(configure("Color_Green", "MODE_MANUAL") == 111);
  CHECK(configure("RED", "bogus") == -1);
  CHECK(configure("gReEn;blue", "MODE_OFF") == 100);
  /* mixed-case names, caseless */
  CHECK(shape_of("SHAPE_SQUARE", 12) == Shape_Square);
  CHECK(shape_of("shape_circle_x", 12) == Shape_Circle);
  CHECK(shape_of("tRI", 3) == Shape_Tri);
  CHECK(shape_of("circus", 6) == -1);
  CHECK(shape_of("Shape_Circle", 11) == -1);
  CHECK(shape_of("a string much longer than any name", 34) == -1);
  CHECK(shape_parse("Shape_Tri", 9, &v) && v == 2);
  CHECK(!shape_parse("shape_tri", 9, &v));
  CHECK(configure("purple", "MODE_ON") == -1);
  CHECK(configure("blue", "on") == -2);
C
);

done_testing;
