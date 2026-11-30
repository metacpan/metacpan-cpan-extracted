package Text::MediaWiki::Parser;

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

use strict;
use warnings;
use utf8;

use Exporter 'import';

use Text::MediaWiki::Parser::Tokenizer;
use Text::MediaWiki::Parser::Builder;
use Text::MediaWiki::Parser::Wikicode;

our $VERSION = '0.003';

our @EXPORT_OK = qw(parse);
our @EXPORT    = qw(parse);

sub parse {
    my ($text, %opts) = @_;
    $text = '' unless defined $text;
    my $tokens = Text::MediaWiki::Parser::Tokenizer->new->tokenize(
        $text, 0, $opts{skip_style_tags});
    return Text::MediaWiki::Parser::Builder->new->build($tokens);
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser - Parse MediaWiki wikicode

=head1 SYNOPSIS

    use Text::MediaWiki::Parser;

    my $code = parse("'''Foo''' is a [[bar]] with {{a|template}}.");

    print $code->to_str;          # identical to the input
    print $code->strip_code;      # "Foo is a bar with ."

    for my $template ($code->filter_templates) {
        print $template->name->to_str, "\n";
    }

=head1 DESCRIPTION

A Perl port of mwparserfromhell: it turns wikicode into a tree of nodes
(templates, arguments, links, headings, tags, tables) and back again. The
rebuild is exact - C<< $code->to_str >> returns the original text byte for
byte, which makes the tree safe to inspect without losing anything.

Parsing is two steps, as in the original: the tokenizer produces a flat token
list and the builder assembles the tree.

=head2 Functions

=over 4

=item B<parse>(I<$text>, I<%options>)

Returns a L<Text::MediaWiki::Parser::Wikicode>. I<$text> must be a decoded
character string. The only option is I<skip_style_tags>: when true, C<''> and
C<'''> are treated as plain text, which avoids the ambiguity of crossed
italics and bold.

=back

=head2 Limitations

These are inherited from the original and are deliberate:

=over 4

=item *

Markup produced by a template is invisible: C<{{end-bold}}> containing
C<< </b> >> cannot close a bold tag that was opened in the page.

=item *

A template adjacent to an external link, as in C<http://example.com{{foo}}>,
is treated as part of the link.

=item *

Crossed constructs such as C<{{echo|''Hello}}, world!''> cannot be represented
as a tree, so the first one is left as plain text. Use I<skip_style_tags> when
only the text matters.

=item *

Localised namespace names are not recognised, so C<[[File:...]]> is parsed as
an ordinary wikilink.

=back

=head1 EXAMPLES

=head2 Filtering

    my $code = parse(<<'WIKI');
    {{Infobox software
    | name = Example
    | latest = 1.0
    | released = {{date|2026}}
    }}
    == History ==
    First release was {{version|1.0}}. See [[Example]].<ref>Source</ref>
    WIKI

    my @all       = $code->filter_templates;                          # nested too
    my @top       = $code->filter_templates(recursive => 0);         # page level only
    my @infoboxes = $code->filter_templates(matches => qr/^\{\{Infobox/);
    my @refs      = $code->filter_tags(matches => '^<ref');
    my @text      = $code->filter_text(matches => qr/release/);

I<matches> can be a coderef, a C<qr//>, or a regex string searched in the
node's string form. The default is a case-insensitive, dot-all search;
I<flags> overrides this. I<recursive> defaults to true; with a false value
only immediate nodes are visited.

=head2 Editing

Using the same C<$code>:

    my ($infobox) = $code->filter_templates(matches => qr/^\{\{Infobox/);

    $infobox->add('license', 'MIT');   # add or overwrite a parameter
    $infobox->remove('latest');        # remove a parameter by name
    $infobox->name('New name');        # rename the template
    $code->remove($infobox);           # remove the template from the page

    my ($link) = $code->filter_wikilinks;
    $link->title('New title');         # [[old]] -> [[New title]]
    $link->text('display');            # [[New title|display]]

    my ($ref) = $code->filter_tags(matches => '^<ref');
    $ref->attrs([                      # replace all tag attributes
        Text::MediaWiki::Parser::Node::Attribute->new(
            name => 'name', value => 'source', pad_first => ' ' ),
    ]);

C<Wikicode-E<gt>replace> and C<Wikicode-E<gt>remove> search the whole tree, so
any node returned by a C<filter_*> method can be edited or removed.
C<Template-E<gt>name> and C<Tag-E<gt>attrs> accept new values; C<attrs> is a
mutable array reference.

=head2 Sections

    my ($lead, $history) = $code->get_sections(
        levels => [2], include_lead => 1 );
    print $history->to_str;

    # Sections share their nodes with the page.
    $history->replace($history->nodes->[0], "== Past ==");
    print $code->to_str;               # the heading changed everywhere

See L<Text::MediaWiki::Parser::Wikicode/get_sections> for I<levels>,
I<matches>, I<flat>, I<include_lead> and I<include_headings>.

=head1 AUTHOR

Valerii Dundukov aka chicagoist <le.legioner@gmail.com>

=head1 LICENSE

MIT. This is a port of mwparserfromhell; the copyright notice of Ben Kurtovic
applies to the ported code. See LICENSE in the distribution root.

=cut
