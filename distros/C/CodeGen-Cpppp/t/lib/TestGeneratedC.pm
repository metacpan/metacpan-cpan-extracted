package TestGeneratedC;
use v5.20;
use warnings;
use experimental 'signatures';
use Test2::V0 '!subtest';
use Test2::Tools::Subtest 'subtest_streamed';
use File::Temp;
use Exporter 'import';
our @EXPORT= qw( generated_c_ok c_compiler enum_api );

=head1 DESCRIPTION

Tests for generated C code, written so that the test file shows what the
generator emits, and so that a failure says how much it matters.

  generated_c_ok('name',
     code   => $generated_text,
     expect => <<'C',
  bool parse(const char *str) {
  @body
     if (str[0] == 'x')
        return true;
  @end
     return false;
  }
  C
     checks => <<'C',
  CHECK(parse("x"));
  CHECK(!parse("y"));
  C
  );

This runs up to three tests in a subtest:

=over

=item body

Each section of C<expect> between a C<@body> line and an C<@end> line must
occur in the generated code, in that order, when C comments are removed and
every run of whitespace is treated as a single space.  This is the part that matters: a failure means the
generated logic has changed.

=item wrapper

The whole of C<expect> (without the marker lines) must be identical to the
generated code.  This fails for any change at all, including indentation.

=item compile

If C<checks> is given and a C compiler is available, the generated code is
compiled with warnings as errors, followed by a C<main> function containing
the checks, and the program must print C<PASS>.  The macro C<CHECK(expr)>
reports a failed expression.

=back

If 'body' and 'compile' pass and only 'wrapper' fails, the change is one of
formatting or of the code around the bodies, and the expected text can be
replaced with the new output.  Run the test with C<SHOW_GENERATED=1> to print
the new text with the marker lines in place, ready to paste.

Other options:

=over

=item head

C code placed before the generated code when compiling.  Defaults to
C<#include> lines for common headers.

=item files

A hashref of C<< { filename => content } >> of additional files to compile
and link with the generated code.

=back

=cut

my $cc;
sub c_compiler {
   $cc //= (grep { system("$_ --version >/dev/null 2>&1") == 0 } $ENV{CC} || (), 'cc', 'gcc')[0] // '';
}

our $default_head= <<'C';
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <ctype.h>
#include <stdio.h>
C

# Split expected text into the plain text and the list of marked bodies
sub _parse_expect($text) {
   my (@bodies, $plain, $cur);
   $plain= '';
   for (split /^/m, $text) {
      if (/^\s*\@body\s*$/) {
         die "\@body inside \@body" if defined $cur;
         $cur= '';
      } elsif (/^\s*\@end\s*$/) {
         die "\@end without \@body" unless defined $cur;
         push @bodies, $cur;
         $cur= undef;
      } else {
         $cur .= $_ if defined $cur;
         $plain .= $_;
      }
   }
   die "\@body without \@end" if defined $cur;
   return ($plain, \@bodies);
}

# Remove C comments (and the whitespace before them) from the text, leaving
# string literals alone.  Returns the new text and an array which maps each
# offset in it to the offset in the original.
sub _strip_comments($text) {
   my ($out, @map)= ('');
   while ($text =~ m{\G(?: \s* /\* .*? \*/ | \s* //[^\n]* | ( "(?:[^"\\\n]|\\.)*" | . ) )}gsx) {
      next unless defined $1;
      $out .= $1;
      push @map, $-[1] .. $+[1]-1;
   }
   push @map, length $text;
   return ($out, \@map);
}

# Find each body in the code, in order, ignoring comments and differences of
# whitespace.  Returns the list of [start,end] offsets, with undef for bodies
# not found.
sub _find_bodies($code, $bodies) {
   my ($stripped, $map)= _strip_comments($code);
   my $pos= 0;
   my @found;
   for (@$bodies) {
      my $re= join '\s+', map quotemeta, split ' ', (_strip_comments($_))[0];
      pos($stripped)= $pos;
      if (length $re && $stripped =~ /$re/g) {
         push @found, [ $map->[$-[0]], $map->[$+[0]-1]+1 ];
         $pos= $+[0];
      } else {
         push @found, undef;
      }
   }
   return @found;
}

# Generate the text which could be pasted as the new 'expect'
sub _with_markers($code, @found) {
   for (reverse grep defined, @found) {
      my ($start, $end)= @$_;
      # Widen to whole lines, if nothing else is on those lines
      my $before= substr($code, 0, $start) =~ /(?:\A|\n)([ \t]*)\z/? length $1 : undef;
      my $after=  substr($code, $end) =~ /\A([ \t]*(?:\n|\z))/? length $1 : undef;
      next unless defined $before && defined $after;
      substr($code, $end+$after, 0, "\@end\n");
      substr($code, $start-$before, 0, "\@body\n");
   }
   return $code;
}

sub _first_difference($got, $expect) {
   my @got= split /^/m, $got;
   my @exp= split /^/m, $expect;
   my $i= 0;
   $i++ while $i < @got && $i < @exp && $got[$i] eq $exp[$i];
   my $show= sub ($lines) {
      join '', map sprintf("   %4d: %s\n", $_+1, defined $lines->[$_]? $lines->[$_] =~ s/\n\z//r : '(end of text)'),
         grep $_ <= @$lines, $i .. $i+4;
   };
   return "First difference at line ".($i+1)."\n expected:\n".$show->(\@exp)." got:\n".$show->(\@got);
}

sub generated_c_ok($name, %opts) {
   my $code= $opts{code};
   my ($plain, $bodies)= _parse_expect($opts{expect});
   subtest_streamed $name => sub {
      my @found= _find_bodies($code, $bodies);
      my @missing= grep !defined $found[$_], 0..$#found;
      ok( !@missing, 'body' )
         or diag map "Body not found in generated code (ignoring whitespace and comments):\n$bodies->[$_]", @missing;

      ok( $code eq $plain, 'wrapper' )
         or diag _first_difference($code, $plain),
            (@missing? () : "Only the formatting or surrounding code has changed.\n"),
            ($ENV{SHOW_GENERATED}? () : "Set SHOW_GENERATED=1 to see the new text for 'expect'.\n");
      if ($ENV{SHOW_GENERATED}) {
         diag "---- generated '$name' ----\n"._with_markers($code, @found)."---- end ----\n";
      } else {
         note $code;
      }

      if (defined $opts{checks}) {
         SKIP: {
            skip "No C compiler", 1 unless c_compiler();
            my $program= join "\n", $opts{head} // $default_head, $code, <<'C1', $opts{checks}, <<'C2';
#define CHECK(expr) if (!(expr)) { printf("FAIL: %s\n", #expr); fail= 1; }
int main() {
   int fail= 0;
C1
   if (!fail) printf("PASS\n");
   return fail;
}
C2
            my %files= ( %{ $opts{files} // {} }, 'test.c' => $program );
            my $dir= File::Temp->newdir;
            for (keys %files) {
               open my $fh, '>', "$dir/$_" or die "open: $!";
               print $fh $files{$_};
               close $fh or die "close: $!";
            }
            my @src= map "$dir/$_", grep /\.c$/, sort keys %files;
            my $compile= `$cc -Wall -Werror -o $dir/test @src 2>&1`;
            my $out= $? == 0? `$dir/test` : "Failed to compile:\n$compile";
            is( $out, "PASS\n", 'compile' );
         }
      }
   };
}

=head2 enum_api

  $c_code= enum_api($enum, %by_name_options);

Generate the declarations, tables, and a pair of functions for an Enum object
the way a simple template would:

  const char * ${symbol_prefix}name($type value);
  bool ${symbol_prefix}parse(const char *str, size_t len, $type *value_out);

=cut

sub enum_api($enum, %by_name_options) {
   my $sym= $enum->symbol_prefix;
   my $type= $enum->type;
   my $indent= sub ($code) { $code =~ s/^(?=.)/   /mgr };
   return join '',
      $enum->generate_declaration, "\n",
      $enum->generate_static_tables(%by_name_options), "\n\n",
      "const char * ${sym}name($type value) {\n",
      $indent->($enum->generate_lookup_by_value), "\n",
      "}\n\n",
      "bool ${sym}parse(const char *str, size_t len, $type *value_out) {\n",
      $indent->($enum->generate_lookup_by_name(%by_name_options)), "\n",
      "}\n";
}

1;
