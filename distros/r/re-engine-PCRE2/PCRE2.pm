package re::engine::PCRE2;
our $VERSION = '0.18';
our $XS_VERSION = $VERSION;
$VERSION = eval $VERSION;

use 5.010;
use strict;
use XSLoader ();

# All engines should subclass the core Regexp package
our @ISA = 'Regexp';

XSLoader::load(__PACKAGE__, $XS_VERSION);

# The options of import, kept in %^H for the patterns compiled in its scope
our @OPTIONS = qw(
  bsr max_pattern_length newline parenslimit
  matchlimit depthlimit recursionlimit heaplimit offsetlimit
  jit dfa strict
);
my %OPTIONS = map { $_ => 1 } @OPTIONS;

sub import {
  my $class = shift;
  if (@_) {
    require Carp;
    Carp::croak("use re::engine::PCRE2 needs OPTION => VALUE pairs") if @_ % 2;
  }
  while (@_) {
    my ($opt, $value) = splice(@_, 0, 2);
    (my $name = $opt) =~ s/^-//;
    $name = 'depthlimit' if $name eq 'recursionlimit';
    Carp::croak("Unknown option $opt of re::engine::PCRE2") unless $OPTIONS{$name};
    Carp::croak("re::engine::PCRE2 option $opt needs an integer >= 0")
      unless defined $value and $value =~ /^[0-9]+\z/;
    $^H{"re::engine::PCRE2/$name"} = $value;
    $^H{'re::engine::PCRE2/opts'} = 1;
  }
  $^H{regcomp} = re::engine::PCRE2::ENGINE();
}

sub unimport {
  delete $^H{regcomp}
    if exists $^H{regcomp} and $^H{regcomp} == re::engine::PCRE2::ENGINE();
  delete @^H{ grep m{^re::engine::PCRE2/}, keys %^H };
}

1;

__END__
=encoding UTF-8

=head1 NAME 

re::engine::PCRE2 - PCRE2 regular expression engine with jit

=head1 SYNOPSIS

    use re::engine::PCRE2;

    if ("Hello, world" =~ /(?<=Hello|Hi), (world)/) {
        print "Greetings, $1!";
    }

=head1 DESCRIPTION

Replaces perl's regex engine in a given lexical scope with PCRE2
regular expressions provided by libpcre2-8.

This provides jit support and faster matching, but may fail in corner
cases. See
L<pcre2compat|http://www.pcre.org/current/doc/html/pcre2compat.html>.
It is typically 50% faster than the core regex engine. See L</BENCHMARKS>.

The goal is to pass the full core re testsuite, identify all
problematic patterns and fall-back to the core re engine.  From the
1996 core tests, 40 currently fail with perl 5.44. 90% of the most popular cpan
modules do work fine already. Note that older perl version do fail
more regression tests. See L</FAILING TESTS>.

Note that some packaged libpcre2-8 libraries do not enable the jit
compiler. C<CFLAGS=-fPIC cmake -DPCRE2_SUPPORT_JIT=ON; make>
PCRE2 then silently falls back to the normal PCRE2 compiler and matcher.

Check with:

  perl -Mre::engine::PCRE2 -e'print re::engine::PCRE2::JIT'

=head1 METHODS

Since re::engine::PCRE2 derives from the C<Regexp> package, you can call
compiled C<qr//> objects with these methods.
See L<PCRE2 NATIVE API MATCH CONTEXT FUNCTIONS|http://www.pcre.org/current/doc/html/pcre2api.html#SEC5>
and L<INFORMATION ABOUT A COMPILED PATTERN|http://www.pcre.org/current/doc/html/pcre2api.html#SEC22>.

With older library versions which do not support a particular info method, undef is returned.
E.g. hasbackslashc and framesize.

=over

=item _alloptions (RX)

The result of pcre2_pattern_info(PCRE2_INFO_ALLOPTIONS) as unsigned integer.

   my $q=qr/(a)/; print $q->_alloptions
   => 64

64 stands for PCRE2_DUPNAMES which is always set. See F<pcre2.h>

=item _argoptions (RX)

The result of pcre2_pattern_info(PCRE2_INFO_ARGOPTIONS) as unsigned integer.

   my $q=qr/(a)/i; print $q->_argoptions
   => 72

72 = 64+8
64 stands for PCRE2_DUPNAMES which is always set.
8 for PCRE2_CASELESS.
See F<pcre2.h>

=item backrefmax (RX)

Return the number of the highest back reference in the pattern.

  my $q=qr/(a)\1/; print $q->backrefmax
  => 1
  my $q=qr/(a)(?(1)a|b)/; print $q->backrefmax
  => 1

=item bsr (RX)

What character sequences the C<\R> escape sequence matches.
1 means that C<\R> matches any Unicode line ending sequence;
2 means that C<\R> matches only CR, LF, or CRLF.

=item capturecount (RX)

Return the highest capturing subpattern number in the pattern. In
patterns where C<(?|> is not used, this is also the total number of
capturing subpatterns.

  my $q=qr/(a(b))/; print $q->capturecount
  => 2

=item firstbitmap (RX)

In the absence of a single first code unit for a non-anchored pattern,
C<pcre2_compile()> may construct a 256-bit table that defines a fixed set
of values for the first code unit in any match. For example, a pattern
that starts with C<[abc]> results in a table with three bits set. When
code unit values greater than 255 are supported, the flag bit for 255
means "any code unit of value 255 or above". If such a table was
constructed, it is returned as string.

=item firstcodetype (RX)

Return information about the first code unit of any matched string,
for a non-anchored pattern. If there is a fixed first value, for
example, the letter "c" from a pattern such as C<(cat|cow|coyote)>, 1
is returned, and the character value can be retrieved using
L</firstcodeunit>. If there is no fixed first value, but it is known
that a match can occur only at the start of the subject or following a
newline in the subject, 2 is returned. Otherwise, and for anchored
patterns, 0 is returned.

=item firstcodeunit (RX)

Return the value of the first code unit of any matched string in the
situation where L</firstcodetype (RX)> returns 1; otherwise return
0. The value is always less than 256.

  my $q=qr/(cat|cow|coyote)/; print $q->firstcodetype, $q->firstcodeunit
  => 1 99

=item framesize (RX)

Undocumented. Only available since pcre-10.24.
Returns undef on older versions.
The pcre2_match() frame size.

=item hasbackslashc (RX)

Return 1 if the pattern contains any instances of \C, otherwise 0.
Note that \C is forbidden since perl 5.26 (?).
With an older pcre2 library undef will be returned.

=item hascrorlf (RX)

Return 1 if the pattern contains any explicit matches for CR or LF
characters, otherwise 0. An explicit match is either a literal CR or LF
character, or \r or \n.

=item heaplimit (RX, [INT])

Get or set the backtracking heap limit in KiB of the match context of
the pattern. The getter returns the limit set in the pattern with
C<(*LIMIT_HEAP=nnnn)>, else the one set with L</import> or this method,
else undef, for the build-time 'HEAPLIMIT' option, 20000000. See
L</config (OPTION)>. Only since 10.30, the setter dies with earlier
versions.

=item jchanged (RX)

Return 1 if the (?J) or (?-J) option setting is used in the pattern,
otherwise 0. (?J) and (?-J) set and unset the local PCRE2_DUPNAMES
option, respectively.

=item jitsize (RX)

If the compiled pattern was successfully processed by
pcre2_jit_compile(), return the size of the JIT compiled code,
otherwise return zero.

=item lastcodetype (RX)

Returns 1 if there is a rightmost literal code unit that must exist in
any matched string, other than at its start. If there is no such value, 0 is
returned. When 1 is returned, the code unit value itself can be
retrieved using L</lastcodeunit (RX)>. For anchored patterns, a last
literal value is recorded only if it follows something of variable
length. For example, for the pattern C</^a\d+z\d+/> the returned value is
1 (with "z" returned from lastcodeunit), but for C</^a\dz\d/>
the returned value is 0.

=item lastcodeunit (RX)

Return the value of the rightmost literal data unit that must exist in
any matched string, other than at its start, if such a value has been
recorded. If there is no such value, 0 is returned.

=item matchempty (RX)

Return 1 if the pattern might match an empty string, otherwise 0. When
a pattern contains recursive subroutine calls it is not always
possible to determine whether or not it can match an empty
string. PCRE2 takes a cautious approach and returns 1 in such cases.

=item matchlimit (RX, [INT])

Get or set the match_limit of the match context of the pattern. The
getter returns the limit set in the pattern with C<(*LIMIT_MATCH=nnnn)>,
else the one set with L</import> or this method, else undef, for the
build-time 'MATCHLIMIT' option, 10000000. See L</config (OPTION)>.
A match which exceeds the limit dies with "PCRE2 match error: match
limit exceeded".

=item maxlookbehind (RX)

Return the number of characters (not code units) in the longest
lookbehind assertion in the pattern. This information is useful when
doing multi-segment matching using the partial matching
facilities. Note that the simple assertions \b and \B require a
one-character lookbehind. \A also registers a one-character
lookbehind, though it does not actually inspect the previous
character. This is to ensure that at least one character from the old
segment is retained when a new segment is processed. Otherwise, if
there are no lookbehinds in the pattern, \A might match incorrectly at
the start of a new segment.

=item minlength (RX)

If a minimum length for matching subject strings was computed, its
value is returned. Otherwise the returned value is 0. The value is a
number of characters, which in UTF mode may be different from the
number of code units. The value is a lower bound to the length of any
matching string. There may not be any strings of that length that do
actually match, but every string that does match is at least that
long.

=item namecount (RX)

=item nameentrysize (RX)

PCRE2 supports the use of named as well as numbered capturing
parentheses. The names are just an additional way of identifying the
parentheses, which still acquire numbers. Several convenience
functions such as pcre2_substring_get_byname() are provided for
extracting captured substrings by name. It is also possible to extract
the data directly, by first converting the name to a number in order
to access the correct pointers in the output vector. To do the
conversion, you need to use the name-to-number map, which is described
by these three values.

The map consists of a number of fixed-size
entries. namecount gives the number of entries, and
nameentrysize gives the size of each entry in code units;
The entry size depends on the length of the longest name.

The nametable itself is not yet returned.

=item newline (RX)

Get the newline regime.
The default is the build-time 'NEWLINE' option, i.e. 2 on non-windows systems.
See L</config (OPTION)>. Set it with the newline option of L</import>.

=item depthlimit (RX, [INT])

=item recursionlimit (RX, [INT])

Get or set the depth limit of the match context of the pattern, which
was called recursion limit before 10.30. The getter returns the limit
set in the pattern with C<(*LIMIT_DEPTH=nnnn)>, else the one set with
L</import> or this method, else undef, for the build-time 'DEPTHLIMIT'
option. See L</config (OPTION)>.

=item offsetlimit (RX, [INT])

Get or set the offset limit of the match context of the pattern: how
far in the subject an unanchored match may start. Only for patterns
compiled in the scope of C<use re::engine::PCRE2 offsetlimit =E<gt> N>,
which sets PCRE2_USE_OFFSET_LIMIT. Returns undef if not set.

=item size (RX)

Return the size of the compiled pattern in bytes.  This value includes
the size of the general data block that precedes the code units of the
compiled pattern itself. The value that is used when
C<pcre2_compile()> is getting memory in which to place the compiled
pattern may be slightly larger than the value returned by this option,
because there are cases where the code that calculates the size has to
over-estimate. Processing a pattern with the JIT compiler does not
alter the value returned by this option.

=back

=head1 FUNCTIONS

=over

=item import (OPTION => INT, ...)

import lexically sets the PCRE2 engine to be active, and the options for
the patterns compiled in its scope. The options of an outer scope stay
in effect. The names may have a leading C<->, like C<-strict =E<gt> 1>.

    use re::engine::PCRE2 matchlimit => 100_000, strict => 1;

The options of the compile context, see L<PCRE2 NATIVE API COMPILE
CONTEXT FUNCTIONS|http://www.pcre.org/current/doc/html/pcre2api.html#SEC4>:

  bsr            => INT  1 for \R matching any Unicode line ending,
                         2 for only CR, LF, or CRLF (default: 1)
  max_pattern_length => INT
  newline        => INT  see config NEWLINE below (default: 2)
  parenslimit    => INT  nesting depth of parentheses (default: 250)

The options of the match context, see L<PCRE2 NATIVE API MATCH
CONTEXT FUNCTIONS|http://www.pcre.org/current/doc/html/pcre2api.html#SEC5>,
and the methods of the same name:

  matchlimit     => INT  (default: 10000000)
  depthlimit     => INT  (default: 10000000), also recursionlimit
  heaplimit      => INT  in KiB (default: 20000000), since 10.30
  offsetlimit    => INT  how far in the subject a match may start

And for the engine:

  jit    => 0  Do not use the JIT compiler.
  dfa    => 1  Match with pcre2_dfa_match(): the longest of the matches
               at the leftmost position, and no captures. Patterns which
               the DFA matcher does not support, like ones with back
               references, are matched as usual.
  strict => 1  Die instead of falling back to the core regex engine for
               patterns or modifiers which PCRE2 does not support, with
               the reason, e.g. the PCRE2 compilation error.

=item unimport

unimport sets the regex engine to the previous one, and deletes the
options.

=item ENGINE

Returns a pointer to the internal PCRE2 engine, suitable for the
XS API C<<< (regexp*)re->engine >>> field.

=item JIT

Returns 1 or 0, if the JIT engine is available or not.

=item config (OPTION)

Returns build-time information about libpcre2.
Note that some of these options may later be set'able at run-time.

OPTIONS can be one of the following strings:

    JITTARGET
    UNICODE_VERSION
    VERSION

    BSR
    JIT
    LINKSIZE
    MATCHLIMIT
    HEAPLIMIT       (Only since 10.30)
    NEWLINE
    PARENSLIMIT
    DEPTHLIMIT      (Not always defined)
    RECURSIONLIMIT  (Obsolete synonym for DEPTHLIMIT)
    STACKRECURSE    (Obsolete. Always 0 in newer libs)
    UNICODE

The first three options return a string, the rest an integer.
In case of internal errors, e.g. the new option is not yet supported by libpcre,
undef is returned.
See L<http://www.pcre.org/current/doc/html/pcre2api.html#SEC17>.

NEWLINE returns an integer, representing:

   PCRE2_NEWLINE_CR          1
   PCRE2_NEWLINE_LF          2
   PCRE2_NEWLINE_CRLF        3
   PCRE2_NEWLINE_ANY         4  Any Unicode line ending
   PCRE2_NEWLINE_ANYCRLF     5  Any of CR, LF, or CRLF

The default is OS specific.

BSR returns an integer, representing:

   PCRE2_BSR_UNICODE         1
   PCRE2_BSR_ANYCRLF         2

A value of PCRE2_BSR_UNICODE means that C<\R> matches any Unicode line
ending sequence; a value of PCRE2_BSR_ANYCRLF means that C<\R> matches
only CR, LF, or CRLF.

The default is 1 for UNICODE, as all libpcre2 libraries are now compiled
with unicode support builtin. (C<--enable-unicode>).

=back

=head1 BENCHMARKS

    time perl5.24.1 -Mblib t/perl/regexp.t 10000 >/dev/null

Without PCRE2:

    34.327s

With PCRE2:

    17.922s - 50% faster

=head1 FAILING TESTS

About 90% of all core tests and cpan modules do work with re::engine::PCRE2
already, but there are still some unresolved problems.

A pattern is compiled for UTF-8 subjects and for subjects which are not
UTF-8, each when it is first needed. So both are matched by the same
rules as with the core engine, with Unicode rules for UTF-8 subjects, UTF-8
patterns and C</u>, and ASCII rules for C</a> and C</aa>. With libpcre2
before 10.43, C</aa> with C</i> falls back to the core engine. Multi-character
case folds like C<"ss" =~ /\xDF/i> are not supported by PCRE2.

Try the new faster matcher with C<export PERL5OPT=-Mre::engine::PCRE2>.

Known problematic popular modules are: Test-Harness-3.38,
Params-Util-1.07 I<t/12_main.t 552-553, 567-568>, HTML-Parser-3.72
I<(unicode)>, DBI-1.636 I<(EUMM problem)>, DBD-SQLite-1.54
I<(xsubpp)>, Sub-Name-0.21 I<t/exotic_names.t:105>, XML-LibXML-2.0129
I<(local charset)>, Module-Install-1.18 I<unrecognized character after
(?  or (?->, Text-CSV_XS-1.28 I<(unicode)>, YAML-Syck-1.29, MD5-2.03,
XML-Parser-2.44, Module-Build-0.4222, libwww-perl-6.25.

Patterns which PCRE2 can not compile, or handles differently, fall back
to the core engine: code blocks, C</l>, inline C<(?aa)>, C<\b{wb}> and
such, and with older libpcre2 C</xx> and C</aai>. So does a match which
exceeds a resource limit of PCRE2, like the match limit, unless a limit
was set with L</import> or a method, or C<strict =E<gt> 1>.

As of 0.18, with perl 5.44 and libpcre2 10.49, these 40 of the 1996 core
regression tests still fail:

    perl -C -Mblib t/perl/regexp.t | grep -a TODO

    # compile errors with perl specific messages, or not errors in PCRE2
    671, 900..910, 1446, 1478, 1484, 1485, 1495, 1496, 1576, 1582..1586,
    1964

    # captures in repeated groups are not reset, like $2 in "aba" =~ /^(a(b)?)+$/
    941, 942

    # an empty (??{}) code block
    1005

    # \p{L_}
    1638

    # multi-character case folds, like "ss" =~ /\xDF/i and ligatures
    1642, 1648..1651, 1669, 1670, 1672, 1673, 1683..1685

    # caseless [[:lower:]] and [[:upper:]] above latin-1
    1678, 1679

    # \w with the join controls U+200C and U+200D
    1804..1807

Note that core tests suite also reveals that about a similar number of
fails occur with older perls, without PCRE2. Many of them pass with PCRE2.

B<Failures in older perls>:

    -5.12:  629, 1367 (fatal)
    -5.10:  40..51, 90..91, 93..94, 96..97, 105, 356, 539,
            541, 543, 577, 1360, 1416, 1418, 1456..1457,
            1461..1462
    -5.12:  1448, 1521, 1524, 1577..1578, 1594..1596,
            1598, 1674..1675
    -5.14:  1633..1634
    -5.16:  871, 1745, 1789, 1816
    -5.18:  1674..1675, 1856..1857, 1885..1886, 1889
    -5.20:  138..142
    -5.22:  139, 1958, 1965
    -5.24:  1977

Invalid tests for older perls (fatal):

    -5.14: 1684..1996
    -5.20: 1896..1996
    -5.26: 1981..1996

=head1 AUTHORS

Reini Urban <rurban@cpan.org>

=head1 COPYRIGHT

Copyright 2007 E<AElig>var ArnfjE<ouml>rE<eth> Bjarmason.
Copyright 2017 Reini Urban.

The original version was copyright 2006 Audrey Tang
E<lt>cpan@audreyt.orgE<gt> and Yves Orton.

This program is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=cut
