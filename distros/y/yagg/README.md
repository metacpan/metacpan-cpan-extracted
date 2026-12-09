# yagg

[![CI](https://github.com/coppit/yagg/actions/workflows/ci.yml/badge.svg)](https://github.com/coppit/yagg/actions/workflows/ci.yml)

Generate a string generator from a grammar.

Given YACC-like and LEX-like input files, yagg generates a C++ program that
generates all strings of a user-specified length. The YACC-like language
grammar file provides the grammar productions for string generation, along
with optional action blocks that can perform context-sensitive checks in order
to limit the generated strings. The LEX-like terminal generator file provides
specifications that instruct the program how to generate strings for terminals
in the grammar.

If you already have a YACC or Bison parser file, you only need to add
"unaction" blocks to allow the recursive generator to undo the side effects of
the action blocks. If you already have a LEX or FLEX lexer input file, you only
need to remove extraneous code and replace any regular expressions with one of
the terminal generator specifications.

What's it good for? Automated testing, for one thing. Alan Karben at XML Team
used yagg along with sports data to compute the likelihood of all possible
outcomes for certain play situations in baseball.

    # Generate and build a generator for the sample grammar, then run it to
    # print all strings of length 3. The generated code goes in ./output.
    yagg -m -r 3 examples/logical_expressions_simple/logical_expression.yg \
      examples/logical_expressions_simple/logical_expression.lg

See `perldoc yagg` for all the options, and `perldoc yagg::Tutorial` for a
tutorial.

## Dependencies

To use yagg, you need perl 5.8.1 or newer and these modules:

- File::ShareDir
- Parse::Yapp
- Text::Template
- URI

yagg also runs these programs, which it finds in your PATH: cpp, and to build
the generated code, GNU make, a C++ compiler and standard Unix tools such as
ar and find. rsync is needed only to write the generated code to a remote
machine. Set YAGG_MAKE, YAGG_CXX and so on to use other programs;
see the ENVIRONMENT section of `perldoc yagg`. On Windows, use WSL.

## Installation

The easiest way to install is with a CPAN client:

    cpanm yagg

To install by hand, change to the directory where you unpacked this
distribution and run:

    perl Makefile.PL
    make
    make test
    make install

To install without root access, use local::lib or `cpanm -l <directory>`, or
pass `INSTALL_BASE` to Makefile.PL:

    perl Makefile.PL INSTALL_BASE=$HOME/perl5

Then add `$HOME/perl5/bin` to your `PATH` and `$HOME/perl5/lib/perl5` to the
`PERL5LIB` environment variable.

You can also run yagg from the distribution's directory without installing
it:

    perl -Ilib yagg ...

## Documentation

Run `perldoc yagg`, or read it on [MetaCPAN](https://metacpan.org/pod/yagg).
After installation on Unix systems, you can also run `man yagg`.

## Reporting bugs

Please report bugs and feature requests at
<https://github.com/coppit/yagg/issues>.

If "make test" fails, run `make test TEST_VERBOSE=1` and include its output,
along with any output files that the failing test names.

## Copyright

Copyright (c) 2004-2026 David Coppit. All rights reserved, save those granted
by the license. See the file LICENSE for licensing terms.

## Author

David Coppit <david@coppit.org>
