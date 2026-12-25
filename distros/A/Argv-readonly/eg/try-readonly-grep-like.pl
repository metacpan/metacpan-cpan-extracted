#!/usr/bin/perl -w
# Author: Paul Horton, 2026
# License: Perl Artistic License 2.0
#
# Grep like utility to illustrate use of ARGV::readonly::ensure()
#
# Try it out
#
#       % try-readonly-grep-like.pl dog data-file1.txt data-file2.txt
#
# "-" is allowed to represent standard in:
#
#      % cat data-file1.txt | perl try-readonly-grep-like.pl - data-file2.txt
#      % perl try-readonly-grep-like.pl dog data-file1.txt - < data-file2.txt
#
# But protection is provided against redirects or pipes:
#
#     % perl try-readonly-grep-like.pl core '> to-be-clobbered'
#     -->  Can't open < > to-be-clobbered: No such file or directory at try-readonly-grep-like.pl line 43.
#
#     % perl try-readonly-grep-like.pl core '| rm *'
#     -->  Can't open < | rm *: No such file or directory at try-readonly-grep-like.pl line 43.
#

BEGIN{  unshift @INC, '../lib'  }   #Using the local version of ARGV::readonly

use ARGV::readonly();#  Parens prevent immediate calling of ARGV::import

my $usage = "Usage: $0 regex filename...\n";


die $usage  unless @ARGV;

my $regex = shift;
print STDERR "Searching for pattern $regex...\n";

die "Try giving more args\n"  unless @ARGV;

ARGV::readonly::ensure();


# Grep-like dump of input lines matching $regex
while( <> ){
    print if /$regex/;
}
