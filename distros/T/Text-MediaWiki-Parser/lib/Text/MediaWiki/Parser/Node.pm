package Text::MediaWiki::Parser::Node;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless { %args }, $class;
}

sub to_str { die ref($_[0]) . " does not implement to_str()\n" }

# See Wikicode.strip_code(). A node that renders to nothing returns undef.
sub strip_code { return undef }

# Wikicode objects held inside this node, for tree traversal.
sub children { return [] }

# The Wikicode objects this node stores directly, used by Wikicode->replace and
# Wikicode->remove to search the whole tree. Leaf nodes have none.
sub containers { return [] }

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node - Base class for parse tree nodes

=head1 DESCRIPTION

Every node must provide C<to_str>, which rebuilds the wikicode it was parsed
from. Nodes that hold nested C<Wikicode> return their child nodes from
C<children> so that the tree can be walked; nodes that render to visible text
override C<strip_code>.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
