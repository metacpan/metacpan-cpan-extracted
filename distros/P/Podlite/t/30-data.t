#!/usr/bin/perl

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use PodliteRun qw(run_perl);

sub program { join '', map { "$_\n" } @_ }

my $VIEWS = 'print unpack("H*", $DATA), "/", unpack("H*", join("", @DATA)), "/", unpack("H*", join("", <DATA>)), "\n";';

sub views {
    my ( $name, $expected, $source, @switches ) = @_;
    my $run = run_perl( $source, switches => \@switches );
    is( $run->{stdout}, "$expected/$expected/$expected\n", $name ) or diag( $run->{stderr} );
}

sub prints {
    my ( $name, $expected, @lines ) = @_;
    my $run = run_perl( program(@lines) );
    is( $run->{stdout}, $expected, $name ) or diag( $run->{stderr} );
}

# Defects of 1.00

views( 'a paragraph data-table is not data', '',
    program( 'use Podlite;', '=for data-table :mime-type<text/csv>', 'a,b', '', $VIEWS ) );

prints( 'a delimited data-table leaves no tail', "after\n",
    'use Podlite;', '=begin data-table :mime-type<text/csv>', 'a,b', '=end data-table', 'print "after\n";' );

prints( 'data inside a code example is not data', "real\n",
    'use Podlite;', '=begin code', '=data fake', '', '=end code', '=data real', '', 'print while <DATA>;' );

prints( 'data inside a Markdown fence is not data', "[]\n",
    'use Podlite;', '=begin markdown', '~~~', '=data fake', '~~~', '=end markdown', 'print "[", <DATA>, "]\n";' );

prints( 'data inside a code example inside a comment is not data', "[]\n",
    'use Podlite;', '=begin comment', '=begin code', '=data x', '', '=end code', '=end comment',
    'print "[", <DATA>, "]\n";' );

prints( 'a line starting with = and a digit stays in the data', "value\n=42\n",
    'use Podlite;', '=data value', '=42', '', 'print while <DATA>;' );

views( 'CRLF after =data adds no leading newline', '410d0a',
    join( '', map { "$_\r\n" } 'use Podlite;', '=data', 'A', '', $VIEWS ) );

views( 'the last data block keeps its trailing bytes', '41204220200a',
    program( 'use Podlite;', $VIEWS, '=for data', 'A B  ' ) );

{
    my $run = run_perl( program( 'use utf8;', 'use Podlite;', "=para \x{c6}\x{92}", '', 'print "ok\n";' ),
        switches => ['-CS'] );
    is( $run->{stdout}, "ok\n", 'decoded text above U+00FF is stripped' ) or diag( $run->{stderr} );
}

{
    my $run = run_perl( program( 'use utf8;', 'use Podlite;', '=begin data', "\x{e6}\x{bc}\x{a2}", '=end data',
        'print while <DATA>;' ), switches => ['-CS'] );
    is( $run->{stdout}, "\x{e6}\x{bc}\x{a2}\n", 'decoded data above U+00FF is read through the handle' )
        or diag( $run->{stderr} );
}

# Behaviour kept from 1.00

prints( 'data directly inside a comment is data', "hidden\n",
    'use Podlite;', '=begin comment', '=data hidden', '', '=end comment', 'print while <DATA>;' );



views( 'three forms in source order', '410a420a430a',
    program( 'use Podlite;', '=begin data', 'A', '=end data', '=for data', 'B', '', '=data C', '', $VIEWS ) );

views( 'raw bytes pass unchanged', 'ff0a', "use Podlite;\n=begin data\n\xff\n=end data\n$VIEWS\n" );

views( 'UTF-8 bytes pass unchanged', 'e6bca20a',
    program( 'use Podlite;', "=data \x{e6}\x{bc}\x{a2}", '', $VIEWS ) );

views( 'abbreviated data starts after the first space', '2020580a', program( 'use Podlite;', '=data   X', '', $VIEWS ) );

views( 'abbreviated data starts after a tab', '580a', program( 'use Podlite;', "=data\tX", '', $VIEWS ) );

views( 'an indented data block loses its margin', '20202020580a',
    "use Podlite;\nif (1) {\n    =begin data\n\tX\n    =end data\n}\n$VIEWS\n" );

prints( 'the handle reads the scalar', "5a0a/410a/5a0a\n",
    'use Podlite;', '=data A', '', '$DATA = "Z\n";', $VIEWS );

{
    my $run = run_perl( program( 'use Podlite;', "=data \x{c3}\x{a9}", '',
        '$DATA = "Z\n"; print join(",", map ord, split //, $DATA), "/", join(",", map ord, split //, $DATA[0]), "/", join(",", map ord, split //, scalar <DATA>), "\n";' ),
        switches => ['-CS'] );
    is( $run->{stdout}, "90,10/233,10/90,10\n", 'decoded Latin-1 data keeps one scalar for the handle' )
        or diag( $run->{stderr} );
}

prints( 'BEGIN sees data declared below', "early=later\n",
    'use Podlite;', 'BEGIN { print "early=", $main::DATA }', '=data later', '', '1;' );

prints( 'a native data section owns the handle', "[native\n]embedded\n",
    'use Podlite;', '=data embedded', '', 'print "[", scalar(<DATA>), "]$DATA";', '__DATA__', 'native' );

# Test blocks of specification 3.0

prints( 'data in a fixture body is not data', "real\n",
    'use Podlite;', '=begin test', '=begin fixture', '=data inside-fixture', '=end fixture', '=end test', '=data real',
    '', 'print join("|", @DATA);' );

prints( 'an indented abbreviated fixture ends at the next directive', "real\n",
    'use Podlite;', '=begin pod', '    =fixture', '    =data real', '', '=end pod', 'print join("|", @DATA);' );

prints( 'data in a test outside a fixture is data', "kept\n",
    'use Podlite;', '=begin test', '=data kept', '', '=end test', 'print join("|", @DATA);' );

# Specification 3.0: a directive ends an implicit code block

prints( 'an indented directive ends an indented code run inside pod', "example\n|real\n",
    'use Podlite;', '=begin pod', '    my $sample;', '    =data example', '', '=end pod', '=data real', '',
    'print join("|", @DATA);' );

prints( 'an indented directive after an indented line in a para', "in-para\n",
    'use Podlite;', '=begin para', '    sample', '    =data in-para', '', '=end para', 'print join("|", @DATA);' );

prints( 'an indented directive after an indented line in a comment', "in-comment\n",
    'use Podlite;', '=begin comment', '    sample', '    =data in-comment', '', '=end comment', 'print join("|", @DATA);' );

views( 'an indented user block name stays in the data', '7265616c0a202020203d466f6f206261720a',
    program( 'use Podlite;', '=begin pod', '=data real', '    =Foo bar', '', '=end pod', $VIEWS ) );

# Continuation lines of =begin data carry configuration, not data

views( 'continuation lines of =begin data are configuration', '41413d3d0a',
    program( 'use Podlite;', q{=begin data :key<d> :filename<x.png> :mime-type('image/png')},
        '= :access-time<2022-01-01T00:00:00Z> :modify-time<2022-01-02T10:00:00Z>', '= :encoding<base64>', 'AA==',
        '=end data', $VIEWS ) );

views( 'a value in braces continues on a continuation line', '410a',
    program( 'use Podlite;', '=begin data :m{a=>1,', '= b=>2}', 'A', '=end data', $VIEWS ) );

views( 'a continuation-like line after the body is data', '410a3d20780a',
    program( 'use Podlite;', '=begin data', 'A', '= x', '=end data', $VIEWS ) );

views( 'a continuation-like line at another margin is data', '20203d20780a',
    program( 'use Podlite;', '=begin data', '  = x', '=end data', $VIEWS ) );

views( 'a bare = is data', '3d0a3d203a63617074696f6e3c583e0a410a',
    program( 'use Podlite;', '=begin data', '=', '= :caption<X>', 'A', '=end data', $VIEWS ) );

views( 'a continuation with a no-break space is data', '3dc2a03a783c313e0a410a',
    program( 'use Podlite;', '=begin data', "=\x{c2}\x{a0}:x<1>", 'A', '=end data', $VIEWS ) );

views( 'a continuation after a tab is configuration', '410a',
    program( 'use Podlite;', '=begin data', "=\t:x<1>", 'A', '=end data', $VIEWS ) );

done_testing();
