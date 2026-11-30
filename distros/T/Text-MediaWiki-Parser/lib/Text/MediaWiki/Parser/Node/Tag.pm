package Text::MediaWiki::Parser::Node::Tag;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use parent 'Text::MediaWiki::Parser::Node';
use Text::MediaWiki::Parser::Wikicode;
use Text::MediaWiki::Parser::Definitions qw(is_visible);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;

    my $self = bless {}, $class;
    $self->{tag} = Text::MediaWiki::Parser::Wikicode->coerce($args{tag});
    $self->{closing_tag} = $self->{tag};
    $self->{contents} = Text::MediaWiki::Parser::Wikicode->coerce($args{contents});
    $self->{attrs} = $args{attrs} || [];

    my $wiki_markup = $args{wiki_markup};
    $self->{wiki_markup} = $wiki_markup ? "$wiki_markup" : undef;
    $self->{closing_wiki_markup} = $self->{wiki_markup};

    $self->{self_closing} = $args{self_closing} ? 1 : 0;
    $self->{invalid}      = $args{invalid}      ? 1 : 0;
    $self->{implicit}     = $args{implicit}     ? 1 : 0;
    $self->{padding}      = defined $args{padding} ? "$args{padding}" : '';

    if (defined $args{closing_tag}) {
        $self->{closing_tag} =
            Text::MediaWiki::Parser::Wikicode->coerce($args{closing_tag});
    }
    my $separator = $args{wiki_style_separator};
    $self->{wiki_style_separator} = $separator ? "$separator" : undef;

    if (defined $args{closing_wiki_markup}) {
        my $closing = $args{closing_wiki_markup};
        $self->{closing_wiki_markup} = $closing ? "$closing" : undef;
    }
    return $self;
}

sub tag {
    my $self = shift;
    if (@_) {
        my $tag = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] );
        $self->{tag} = $self->{closing_tag} = $tag;
    }
    return $self->{tag};
}

sub contents            { $_[0]{contents} }

sub attrs {
    my $self = shift;
    if (@_) {
        my $attrs = $_[0];
        $attrs = [] unless defined $attrs;
        die "attrs must be an array reference\n" unless ref $attrs eq 'ARRAY';
        $self->{attrs} = $attrs;
    }
    return $self->{attrs};
}

sub attributes { shift->attrs(@_) }
sub wiki_markup {
    my $self = shift;
    if (@_) {
        my $value = $_[0];
        $self->{wiki_markup} = $value ? "$value" : undef;
        $self->{closing_wiki_markup} = $self->{wiki_markup}
          if !$value || !$self->{closing_wiki_markup};
    }
    return $self->{wiki_markup};
}

sub self_closing {
    my $self = shift;
    $self->{self_closing} = $_[0] ? 1 : 0 if @_;
    return $self->{self_closing};
}
sub invalid {
    my $self = shift;
    $self->{invalid} = $_[0] ? 1 : 0 if @_;
    return $self->{invalid};
}

sub implicit {
    my $self = shift;
    $self->{implicit} = $_[0] ? 1 : 0 if @_;
    return $self->{implicit};
}

sub padding {
    my $self = shift;
    if (@_) {
        my $value = $_[0];
        if (!$value) {
            $self->{padding} = '';
        }
        else {
            my $text = "$value";
            die "padding must be entirely whitespace\n"
              unless $text =~ /\A\s*\z/;
            $self->{padding} = $text;
        }
    }
    return $self->{padding};
}
sub closing_tag {
    my $self = shift;
    $self->{closing_tag} = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] )
      if @_;
    return $self->{closing_tag};
}
sub wiki_style_separator { $_[0]{wiki_style_separator} }
sub closing_wiki_markup { $_[0]{closing_wiki_markup} }

sub containers {
    my $self = shift;
    my @lists = ( $self->{tag}, $self->{contents}, $self->{closing_tag} );
    push @lists, map { @{ $_->containers } } @{ $self->{attrs} };
    return \@lists;
}

sub to_str {
    my $self = shift;

    if ($self->{wiki_markup}) {
        my $attrs = join '', map { $_->to_str } @{ $self->{attrs} };
        my $padding   = $self->{padding} // '';
        my $separator = $self->{wiki_style_separator} // '';
        if ($self->{self_closing}) {
            return $self->{wiki_markup} . $attrs . $padding . $separator;
        }
        my $close = $self->{closing_wiki_markup} // '';
        return $self->{wiki_markup} . $attrs . $padding . $separator
            . $self->{contents}->to_str . $close;
    }

    my $result = ($self->{invalid} ? '</' : '<') . $self->{tag}->to_str;
    $result .= join '', map { $_->to_str } @{ $self->{attrs} };
    if ($self->{self_closing}) {
        $result .= $self->{padding} . ($self->{implicit} ? '>' : '/>');
    } else {
        $result .= $self->{padding} . '>' . $self->{contents}->to_str;
        $result .= '</' . $self->{closing_tag}->to_str . '>';
    }
    return $result;
}

sub children {
    my $self = shift;
    my @children;
    push @children, @{ $self->{tag}->nodes } unless $self->{wiki_markup};
    for my $attr (@{ $self->{attrs} }) {
        push @children, $attr->children->@*;
    }
    unless ($self->{self_closing}) {
        push @children, @{ $self->{contents}->nodes };
        if (!$self->{wiki_markup} && $self->{closing_tag}) {
            push @children, @{ $self->{closing_tag}->nodes };
        }
    }
    return \@children;
}

sub strip_code {
    my ($self, %opts) = @_;
    return undef unless @{ $self->{contents}{nodes} };
    return undef unless is_visible($self->{tag}->to_str);
    return $self->{contents}->strip_code(%opts);
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Tag - An HTML-style tag

=head1 DESCRIPTION

Covers both real tags, C<< <ref name="x">body</ref> >>, and the tags the parser
synthesises from wiki markup: bold and italics (C<'''> and C<''>), list items,
horizontal rules and table rows and cells. C<wiki_markup> holds the markup that
stands in for the angle brackets, C<self_closing> and C<implicit> describe tags
such as C<< <br> >>, and C<padding> preserves whitespace before the closing
bracket of an open tag.

=head2 Methods

=over 4

=item B<tag>(I<$value>)

The tag name as a C<Wikicode>. With an argument, replaces both the opening and
the closing tag names.

=item B<closing_tag>(I<$value>)

The closing tag name. With an argument, replaces only the closing name, which
is useful for deliberately mismatched tags.

=item B<wiki_markup>(I<$value>)

The wiki markup that stands in for angle brackets, or C<undef> for a normal
HTML-style tag. Setting it also updates the closing markup when the current
closing markup is empty or the new value is cleared.

=item B<self_closing>(I<$bool>)

Whether the tag closes itself. Without an argument, returns the current flag;
with one, sets it.

=item B<invalid>(I<$bool>)

Whether this is a closing tag such as C<< </ref> >>. With an argument, sets
the flag.

=item B<implicit>(I<$bool>)

Whether a self-closing tag may omit the slash, as in C<< <br> >>. With an
argument, sets the flag.

=item B<padding>(I<$value>)

The whitespace before the closing bracket of an opening tag. With an argument,
replaces it; the value must consist only of whitespace.

=item B<attrs>(I<$arrayref>), B<attributes>(I<$arrayref>)

The tag attributes as an array reference of
L<Text::MediaWiki::Parser::Node::Attribute> objects. Without an argument,
returns the current list; with an array reference, replaces it. An C<undef>
clears the list. The returned list is also mutable in place.

=back

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
