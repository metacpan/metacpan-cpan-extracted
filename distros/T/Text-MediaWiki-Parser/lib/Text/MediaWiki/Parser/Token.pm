package Text::MediaWiki::Parser::Token;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

# Intermediate tokens produced by the tokenizer and consumed by the builder.
# A token is an array reference; slot 0 is the token type and the remaining
# slots hold the attributes of that type:
#
#   Text                    [1] text
#   ExternalLinkOpen        [1] brackets
#   ExternalLinkSeparator   [1] suppress_space
#   HeadingStart            [1] level
#   HTMLEntityHex           [1] char
#   TagAttrQuote            [1] char
#   TagAttrStart            [1] pad_first, [2] pad_before_eq, [3] pad_after_eq
#   TagOpenOpen             [1] wiki_markup, [2] invalid
#   TagOpenClose            [1] wiki_markup
#   TagCloseOpen            [1] wiki_markup, [2] padding
#   TagCloseSelfclose       [1] padding, [2] implicit
#
# Every other token has only the type slot. Missing attributes are simply
# absent, so the builder uses defaults such as C< // '' > where the original
# token had no such key.

use strict;
use warnings;

our $VERSION = '0.003';

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Token - Token layout

=head1 DESCRIPTION

Tokens are the intermediate representation between the tokenizer and the
builder. They are plain array references: the first element is the token type,
and the following elements are the attributes of that token type (see the
comment at the top of the module for the full table).

Arrays are used instead of hashes because the tokenizer creates hundreds of
thousands of tokens for a large wiki and a hash per token is both slower to
build and slower to read.

This module is an implementation detail of L<Text::MediaWiki::Parser> and may
change without notice.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
