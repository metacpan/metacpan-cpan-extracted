#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use v5.20;
use warnings;
use experimental "signatures";
use CodeGen::Cpppp;
use CodeGen::Cpppp::Template 'create_template';

# Each example is a set of named templates and the expected output of 'main'.
# Templates refer to eachother as $T{name}.
our %T;
sub example($name, $templates, %expect) {
   subtest $name => sub {
      local %T;
      my @t= @$templates;
      while (my ($tname, $src)= splice @t, 0, 2) {
         $T{$tname}= create_template(source => \$src, file => "$name/$tname");
      }
      my $out= CodeGen::Cpppp->new->new_template($T{main})->output;
      is( $out->get($_), $expect{$_}, "section $_" )
         for sort keys %expect;
   };
}

example multiline_and_two_levels => [
   leaf => <<'C',
leaf1();

leaf2();
C
   mid => <<'C',
while (x) {
    ${{ template($main::T{leaf}) }}
}
C
   main => <<'C' ],
if (cond) {
   ${{ template($main::T{mid}) }}
}
C
   private => <<'C';
if (cond) {
   while (x) {
       leaf1();

       leaf2();
   }
}
C

example statement_form => [
   leaf => <<'C',
leaf();
C
   main => <<'C' ],
before();
## template($main::T{leaf}) for 1..2;
after();
C
   private => <<'C';
before();
leaf();
leaf();
after();
C

example toggle_sections => [
   getter => <<'C',
## param $name;
## param $type = 'int';
## section PUBLIC;
extern $type get_$name(void);
## section PRIVATE;
static $type cached_$name;
## section CALLER;
$type $name= get_$name();
if (!$name)
   return false;
## section PUBLIC;
extern void set_$name($type);
C
   main => <<'C' ],
bool process() {
   ${{ template($main::T{getter}, name => 'width') }}
   ${{ template($main::T{getter}, name => 'ratio', type => 'float') }}
   return width * ratio > 1;
}
C
   public => <<'C',
extern int get_width(void);
extern void set_width(int);
extern float get_ratio(void);
extern void set_ratio(float);
C
   private => <<'C';
static int cached_width;
static float cached_ratio;
bool process() {
   int width= get_width();
   if (!width)
      return false;
   float ratio= get_ratio();
   if (!ratio)
      return false;
   return width * ratio > 1;
}
C

example section_only_child => [
   decl => <<'C',
## param $name;
## section PUBLIC;
extern int $name;
C
   main => <<'C' ],
void init() {
   ${{ template($main::T{decl}, name => 'a') }}
   a= 1;
}
C
   public => "extern int a;\n",
   private => <<'C';
void init() {
   a= 1;
}
C

example methods_called_later => [
   vec => <<'C',
## param $type;
## (my $t= $type) =~ s/\W+/_/g;
## section PUBLIC;
typedef struct vec_$t vec_${t}_t;
## section CALLER;
## sub append($vec, $val) {
if (!vec_${t}_append(&$vec, $val))
   goto fail;
## }
## sub count($vec) { "vec_${t}_count($vec)" }
C
   main => <<'C' ],
## my $v= template($main::T{vec}, type => 'long');
int fill(vec_long_t *v) {
   for (int i= 0; i < 10; i++) {
      ${{ $v->append('v', 'i') }}
      if (i & 1) {
         ${{ $v->append('v', '-i') }}
      }
   }
   return ${{ $v->count('v') }};
}
## $v->append('global_v', 0);
C
   public => "typedef struct vec_long vec_long_t;\n",
   private => <<'C';
int fill(vec_long_t *v) {
   for (int i= 0; i < 10; i++) {
      if (!vec_long_append(&v, i))
         goto fail;
      if (i & 1) {
         if (!vec_long_append(&v, -i))
            goto fail;
      }
   }
   return vec_long_count(v);
}
if (!vec_long_append(&global_v, 0))
   goto fail;
C

example own_sub_in_interpolation => [
   main => <<'C' ],
## sub check($expr) {
if (!($expr)) {
   log_failure("$expr");
   return false;
}
## }
bool validate(int a, int b) {
   ${{ check("a > 0") }}
   ${{ check("b > a") }}
   return true;
}
C
   private => <<'C';
bool validate(int a, int b) {
   if (!(a > 0)) {
      log_failure("a > 0");
      return false;
   }
   if (!(b > a)) {
      log_failure("b > a");
      return false;
   }
   return true;
}
C

example mid_line => [
   init => <<'C',
{
   .x= 1,
   .y= 2,
}
C
   main => <<'C' ],
struct point p= ${{ template($main::T{init}) }};
C
   private => <<'C';
struct point p= {
                   .x= 1,
                   .y= 2,
                };
C

example top_level_caller_is_private => [
   main => <<'C' ],
one();
## section PUBLIC;
two();
## section CALLER;
three();
## section -1;
four();
C
   public => "two();\n",
   private => "one();\nthree();\nfour();\n";

done_testing;
