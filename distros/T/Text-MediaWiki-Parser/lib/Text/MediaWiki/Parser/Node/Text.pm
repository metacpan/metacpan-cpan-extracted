package Text::MediaWiki::Parser::Node::Text;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use parent 'Text::MediaWiki::Parser::Node';

our $VERSION = '0.003';

sub new {
    my ($class, $value) = @_;
    return bless { value => defined $value ? "$value" : '' }, $class;
}

sub value   { $_[0]{value} }
sub to_str  { $_[0]{value} }
sub strip_code { $_[0]{value} }

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Text - Ordinary text

=head1 DESCRIPTION

Text with no markup in it. It renders to itself both as wikicode and as
stripped text.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
