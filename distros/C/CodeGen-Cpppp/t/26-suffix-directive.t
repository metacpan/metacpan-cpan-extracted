#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use v5.20;
use warnings;
use CodeGen::Cpppp::Template 'create_template';

# A template line may end with '## KEYWORD EXPR', which applies a perl
# statement modifier to that one line.

sub render { create_template($_[0], (caller)[1,2])->new->output->get }

subtest keywords => sub {
   is( render(<<'C'), "a;\nc;\n", 'if' );
a; ## if 1
b; ## if 0
c;
C
   is( render(<<'C'), "b;\nc;\n", 'unless' );
a; ## unless 1
b; ## unless 0
c;
C
   is( render(<<'C'), "a1;\na2;\nb;\n", 'for' );
a$_; ## for 1..2
b;
C
   is( render(<<'C'), "a1;\na2;\nb;\n", 'while' );
## my $n= 0;
a$n; ## while $n++ < 2
b;
C
   # This was once mistaken for a line of template
   is( render(<<'C'), "a1;\na2;\nb;\n", 'until' );
## my $n= 0;
a$n; ## until $n++ >= 2
b;
C
   is( render(<<'C'), "a;\n", 'with semicolon' );
a; ## if 1;
C
   is( render(<<'C'), "a;\n", 'without space after ##' );
a; ##if 1
C
};

# The directive is not part of the line, and neither is any of the whitespace
# which separates it from the line.
subtest trailing_whitespace => sub {
   is( render("a; ## if 1\n"), "a;\n", 'one space' );
   is( render("a;     ## if 1\n"), "a;\n", 'several spaces' );
   is( render("a;\t ## if 1\n"), "a;\n", 'tab and space' );
   is( render("a;\t## if 1\n"), "a;\n", 'tab' );
   is( render("a; \t\t## if 1\n"), "a;\n", 'space and tabs' );
   is( render("a;    ## for 1..2\nb;   ## until 1\nc;\n"), "a;\na;\nc;\n", 'each keyword' );
   is( render("   a;   ## if 1\n"), "   a;\n", 'indent is preserved' );
};

subtest not_a_directive => sub {
   is( render("a; ## comment\n"), "a; ## comment\n", 'other words after ##' );
   is( render("a;## if 1\n"), "a;## if 1\n", 'no space before ##' );
   is( render("a ## b ## if 1\n"), "a ## b\n", '## without a keyword is text, before the directive' );
   is( render("a; ## if 1 ## if 0\n"), "a;\n", 'suffix begins at the first ## with a keyword' );
   is( render("a; ## if 0 ## if 1\n"), "", 'and a later ## is a perl comment' );
};

done_testing;
