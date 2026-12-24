package Tree::Simple;
# Test shim: with -It/shim the unchanged Tree::Simple tests run against
# Tree::Indexed::Simple. Never installed.
use strict;
use warnings;
use Tree::Indexed::Simple ();

our $VERSION = '1.34';
our @ISA     = ('Tree::Indexed::Simple');    # import() comes along

1;
