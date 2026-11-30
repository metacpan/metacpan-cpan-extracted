package Text::MediaWiki::Parser::Definitions;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in
# all copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

# Data about markup: URI schemes, parser-blacklisted tags and the HTML entity
# table, ported from mwparserfromhell/definitions.py.

use strict;
use warnings;
use Exporter 'import';
use Text::MediaWiki::Parser::Entities qw(%ENTITY);

our $VERSION = '0.003';

our @EXPORT_OK = qw(
    %URI_SCHEMES %HTML_ENTITIES
    get_html_tag is_parsable is_visible is_single is_single_only is_scheme
);

# Scheme name => whether a run of "//" is required after "scheme:".
our %URI_SCHEMES = (
    bitcoin   => 0,
    ftp       => 1,
    ftps      => 1,
    geo       => 0,
    git       => 1,
    gopher    => 1,
    http      => 1,
    https     => 1,
    irc       => 1,
    ircs      => 1,
    magnet    => 0,
    mailto    => 0,
    mms       => 1,
    news      => 0,
    nntp      => 1,
    redis     => 1,
    sftp      => 1,
    sip       => 0,
    sips      => 0,
    sms       => 0,
    ssh       => 1,
    svn       => 1,
    tel       => 0,
    telnet    => 1,
    urn       => 0,
    worldwind => 1,
    xmpp      => 0,
);

my %PARSER_BLACKLIST = map { $_ => 1 } qw(
    categorytree ce chem gallery graph hiero imagemap inputbox math nowiki
    pre score section source syntaxhighlight templatedata timeline
);

my %INVISIBLE_TAGS = map { $_ => 1 } qw(
    categorytree gallery graph imagemap inputbox math score section
    templatedata timeline
);

my %SINGLE_ONLY = map { $_ => 1 } qw(br wbr hr meta link img);
my %SINGLE      = (%SINGLE_ONLY, map { $_ => 1 } qw(li dt dd th td tr));

my %MARKUP_TO_HTML = (
    '#' => 'li',
    '*' => 'li',
    ';' => 'dt',
    ':' => 'dd',
);

# The named entities of HTML 4, as a name => codepoint map.
our %HTML_ENTITIES = %ENTITY;

sub get_html_tag {
    my ($markup) = @_;
    return $MARKUP_TO_HTML{$markup};
}

sub is_parsable {
    my ($tag) = @_;
    return $PARSER_BLACKLIST{ lc $tag } ? 0 : 1;
}

sub is_visible {
    my ($tag) = @_;
    return $INVISIBLE_TAGS{ lc $tag } ? 0 : 1;
}

sub is_single {
    my ($tag) = @_;
    return $SINGLE{ lc $tag } ? 1 : 0;
}

sub is_single_only {
    my ($tag) = @_;
    return $SINGLE_ONLY{ lc $tag } ? 1 : 0;
}

sub is_scheme {
    my ($scheme, $slashes) = @_;
    $slashes = 1 unless defined $slashes;
    $scheme = lc $scheme;
    return 0 unless exists $URI_SCHEMES{$scheme};
    return 1 if $slashes;
    return $URI_SCHEMES{$scheme} ? 0 : 1;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Definitions - Markup data used by the tokenizer

=head1 DESCRIPTION

Holds the tables that describe valid markup: the URI schemes recognised in
external links, the tags whose contents the parser must not touch (C<nowiki>,
C<math>, C<gallery> and friends), the HTML tags that may stand alone, and the
named HTML entities.

This module is an implementation detail of L<Text::MediaWiki::Parser> and may
change without notice.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
