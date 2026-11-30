package Text::MediaWiki::Parser::Contexts;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

# Bit flags describing where in the markup the tokenizer currently is. They
# decide what is allowed at the current position and whether the current
# parsing route is invalid. Ported from mwparserfromhell/parser/contexts.py.

use strict;
use warnings;
use Exporter 'import';

our $VERSION = '0.003';

our @EXPORT_OK = qw(%CTX describe_context);
our %CTX;

# Local (stack-specific) contexts.
$CTX{TEMPLATE_NAME}        = 1 << 0;
$CTX{TEMPLATE_PARAM_KEY}   = 1 << 1;
$CTX{TEMPLATE_PARAM_VALUE} = 1 << 2;
$CTX{TEMPLATE} = $CTX{TEMPLATE_NAME}
    + $CTX{TEMPLATE_PARAM_KEY}
    + $CTX{TEMPLATE_PARAM_VALUE};

$CTX{ARGUMENT_NAME}    = 1 << 3;
$CTX{ARGUMENT_DEFAULT} = 1 << 4;
$CTX{ARGUMENT} = $CTX{ARGUMENT_NAME} + $CTX{ARGUMENT_DEFAULT};

$CTX{WIKILINK_TITLE} = 1 << 5;
$CTX{WIKILINK_TEXT}  = 1 << 6;
$CTX{WIKILINK} = $CTX{WIKILINK_TITLE} + $CTX{WIKILINK_TEXT};

$CTX{EXT_LINK_URI}   = 1 << 7;
$CTX{EXT_LINK_TITLE} = 1 << 8;
$CTX{EXT_LINK} = $CTX{EXT_LINK_URI} + $CTX{EXT_LINK_TITLE};

$CTX{HEADING_LEVEL_1} = 1 << 9;
$CTX{HEADING_LEVEL_2} = 1 << 10;
$CTX{HEADING_LEVEL_3} = 1 << 11;
$CTX{HEADING_LEVEL_4} = 1 << 12;
$CTX{HEADING_LEVEL_5} = 1 << 13;
$CTX{HEADING_LEVEL_6} = 1 << 14;
$CTX{HEADING} = $CTX{HEADING_LEVEL_1}
    + $CTX{HEADING_LEVEL_2}
    + $CTX{HEADING_LEVEL_3}
    + $CTX{HEADING_LEVEL_4}
    + $CTX{HEADING_LEVEL_5}
    + $CTX{HEADING_LEVEL_6};

$CTX{TAG_OPEN} = 1 << 15;
$CTX{TAG_ATTR} = 1 << 16;
$CTX{TAG_BODY} = 1 << 17;
$CTX{TAG_CLOSE} = 1 << 18;
$CTX{TAG} = $CTX{TAG_OPEN}
    + $CTX{TAG_ATTR}
    + $CTX{TAG_BODY}
    + $CTX{TAG_CLOSE};

$CTX{STYLE_ITALICS}   = 1 << 19;
$CTX{STYLE_BOLD}      = 1 << 20;
$CTX{STYLE_PASS_AGAIN} = 1 << 21;
$CTX{STYLE_SECOND_PASS} = 1 << 22;
$CTX{STYLE} = $CTX{STYLE_ITALICS}
    + $CTX{STYLE_BOLD}
    + $CTX{STYLE_PASS_AGAIN}
    + $CTX{STYLE_SECOND_PASS};

$CTX{DL_TERM} = 1 << 23;

$CTX{HAS_TEXT}        = 1 << 24;
$CTX{FAIL_ON_TEXT}    = 1 << 25;
$CTX{FAIL_NEXT}       = 1 << 26;
$CTX{FAIL_ON_LBRACE}  = 1 << 27;
$CTX{FAIL_ON_RBRACE}  = 1 << 28;
$CTX{FAIL_ON_EQUALS}  = 1 << 29;
$CTX{HAS_TEMPLATE}    = 1 << 30;
$CTX{SAFETY_CHECK} = $CTX{HAS_TEXT}
    + $CTX{FAIL_ON_TEXT}
    + $CTX{FAIL_NEXT}
    + $CTX{FAIL_ON_LBRACE}
    + $CTX{FAIL_ON_RBRACE}
    + $CTX{FAIL_ON_EQUALS}
    + $CTX{HAS_TEMPLATE};

$CTX{TABLE_OPEN}        = 1 << 31;
$CTX{TABLE_CELL_OPEN}   = 1 << 32;
$CTX{TABLE_CELL_STYLE}  = 1 << 33;
$CTX{TABLE_ROW_OPEN}    = 1 << 34;
$CTX{TABLE_TD_LINE}     = 1 << 35;
$CTX{TABLE_TH_LINE}     = 1 << 36;
$CTX{TABLE_CELL_LINE_CONTEXTS} = $CTX{TABLE_TD_LINE}
    + $CTX{TABLE_TH_LINE}
    + $CTX{TABLE_CELL_STYLE};
$CTX{TABLE} = $CTX{TABLE_OPEN}
    + $CTX{TABLE_CELL_OPEN}
    + $CTX{TABLE_CELL_STYLE}
    + $CTX{TABLE_ROW_OPEN}
    + $CTX{TABLE_TD_LINE}
    + $CTX{TABLE_TH_LINE};

$CTX{HTML_ENTITY} = 1 << 37;

# Global contexts.
$CTX{GL_HEADING} = 1 << 0;

# Aggregate contexts.
$CTX{FAIL} = $CTX{TEMPLATE}
    + $CTX{ARGUMENT}
    + $CTX{WIKILINK}
    + $CTX{EXT_LINK_TITLE}
    + $CTX{HEADING}
    + $CTX{TAG}
    + $CTX{STYLE}
    + $CTX{TABLE};

$CTX{UNSAFE} = $CTX{TEMPLATE_NAME}
    + $CTX{WIKILINK_TITLE}
    + $CTX{EXT_LINK_TITLE}
    + $CTX{TEMPLATE_PARAM_KEY}
    + $CTX{ARGUMENT_NAME}
    + $CTX{TAG_CLOSE};

$CTX{DOUBLE} = $CTX{TEMPLATE_PARAM_KEY}
    + $CTX{TAG_CLOSE}
    + $CTX{TABLE_ROW_OPEN};

$CTX{NO_WIKILINKS} = $CTX{TEMPLATE_NAME}
    + $CTX{ARGUMENT_NAME}
    + $CTX{WIKILINK_TITLE}
    + $CTX{EXT_LINK_URI};

$CTX{NO_EXT_LINKS} = $CTX{TEMPLATE_NAME}
    + $CTX{ARGUMENT_NAME}
    + $CTX{WIKILINK_TITLE}
    + $CTX{EXT_LINK};

my @SINGLE_BITS = sort { $a->[1] <=> $b->[1] }
    grep { $_->[1] && (($_->[1] & ($_->[1] - 1)) == 0) && $_->[0] !~ /^GL_/ }
    map  { [ $_, $CTX{$_} ] } keys %CTX;

sub describe_context {
    my ($context) = @_;
    return join '|', map { $_->[0] } grep { $context & $_->[1] } @SINGLE_BITS;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Contexts - Parser state flags

=head1 DESCRIPTION

The tokenizer keeps its position in the markup as an integer of bitwise OR'd
flags: inside a template's name, inside a table cell, inside a heading of
level three, and so on. This module holds those constants.

This module is an implementation detail of L<Text::MediaWiki::Parser> and may
change without notice.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
