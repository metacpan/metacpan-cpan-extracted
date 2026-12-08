#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use v5.20;
use warnings;
use CodeGen::Cpppp::Template 'create_template';

# Line numbers reported by perl need to match the template source, both inside
# an expression that spans lines and for everything following it.
my $class= create_template(<<'C', 'example.cp', 1);
line 1
a ${{ 'L'.__LINE__ }}
b ${{ join ',',
        'M'.__LINE__,
        'N'.__LINE__ }} c ${{ 'O'.__LINE__ }}
d ${{ 'P'.__LINE__ }}
## my $x= __LINE__;
e $x
C
is( $class->new->output->get, <<'C', 'line numbers' );
line 1
a L2
b M4,N5 c O5
d P6
e 7
C

# An expression can't continue across a '##' line
like( dies { create_template(<<'C', 'example.cp', 1) },
line 1
a ${{ foo(
## my $y= 1;
) }}
C
   qr/Unterminated '\$\{\{' at example\.cp line 2/, 'unterminated expression' );

like( dies { create_template("x\ny \${{ never closed\n", 'example.cp', 10) },
   qr/Unterminated '\$\{\{' at example\.cp line 11/, 'unterminated at end of file' );

done_testing;
