package Text::MediaWiki::Parser::Builder;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

# Assembles the token list produced by the tokenizer into a tree of nodes.
# Transliteration of mwparserfromhell/parser/builder.py.

use strict;
use warnings;
use utf8;

use Text::MediaWiki::Parser::Wikicode;
use Text::MediaWiki::Parser::Node::Text;
use Text::MediaWiki::Parser::Node::Template;
use Text::MediaWiki::Parser::Node::Argument;
use Text::MediaWiki::Parser::Node::Wikilink;
use Text::MediaWiki::Parser::Node::ExternalLink;
use Text::MediaWiki::Parser::Node::HTMLEntity;
use Text::MediaWiki::Parser::Node::Heading;
use Text::MediaWiki::Parser::Node::Comment;
use Text::MediaWiki::Parser::Node::Tag;
use Text::MediaWiki::Parser::Node::Attribute;
use Text::MediaWiki::Parser::Node::Parameter;

our $VERSION = '0.003';

my %METHOD = (
    TemplateOpen     => '_handle_template',
    ArgumentOpen     => '_handle_argument',
    WikilinkOpen     => '_handle_wikilink',
    ExternalLinkOpen => '_handle_external_link',
    HTMLEntityStart  => '_handle_entity',
    HeadingStart     => '_handle_heading',
    CommentStart     => '_handle_comment',
    TagOpenOpen      => '_handle_tag',
);

sub new {
    my ($class) = @_;
    return bless { tokens => [], stacks => [] }, $class;
}

sub _push { push @{ $_[0]{stacks} }, [] }

sub _pop {
    my $self = shift;
    return Text::MediaWiki::Parser::Wikicode->new(pop @{ $self->{stacks} });
}

sub _write {
    my ($self, $item) = @_;
    push @{ $self->{stacks}[-1] }, $item;
    return;
}

sub _handle_parameter {
    my ($self, $default) = @_;
    my ($key, $showkey);
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $tok  = pop @{ $self->{tokens} };
        my $type = $tok->[0];
        if ($type eq 'TemplateParamEquals') {
            $key = $self->_pop;
            $showkey = 1;
            $self->_push;
        } elsif ($type eq 'TemplateParamSeparator' || $type eq 'TemplateClose') {
            push @{ $self->{tokens} }, $tok;
            my $value = $self->_pop;
            $key = Text::MediaWiki::Parser::Wikicode->new(
                [ Text::MediaWiki::Parser::Node::Text->new($default) ])
                unless defined $key;
            return Text::MediaWiki::Parser::Node::Parameter->new(
                name => $key, value => $value, showkey => $showkey);
        } else {
            $self->_write($self->_handle_token($tok));
        }
    }
    die "_handle_parameter() missed a close token\n";
}

sub _handle_template {
    my ($self, $tok) = @_;
    my ($name, @params);
    my $default = 1;
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        my $type = $this->[0];
        if ($type eq 'TemplateParamSeparator') {
            $name = $self->_pop unless @params;
            my $param = $self->_handle_parameter($default);
            push @params, $param;
            $default++ unless $param->showkey;
        } elsif ($type eq 'TemplateClose') {
            $name = $self->_pop unless @params;
            die "_handle_template() missed a name\n" unless defined $name;
            return Text::MediaWiki::Parser::Node::Template->new(
                name => $name, params => \@params);
        } else {
            $self->_write($self->_handle_token($this));
        }
    }
    die "_handle_template() missed a close token\n";
}

sub _handle_argument {
    my ($self, $tok) = @_;
    my $name;
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        my $type = $this->[0];
        if ($type eq 'ArgumentSeparator') {
            $name = $self->_pop;
            $self->_push;
        } elsif ($type eq 'ArgumentClose') {
            my $value = $self->_pop;
            return Text::MediaWiki::Parser::Node::Argument->new(
                defined $name ? (name => $name, default => $value) : (name => $value));
        } else {
            $self->_write($self->_handle_token($this));
        }
    }
    die "_handle_argument() missed a close token\n";
}

sub _handle_wikilink {
    my ($self, $tok) = @_;
    my $title;
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        my $type = $this->[0];
        if ($type eq 'WikilinkSeparator') {
            $title = $self->_pop;
            $self->_push;
        } elsif ($type eq 'WikilinkClose') {
            my $value = $self->_pop;
            return Text::MediaWiki::Parser::Node::Wikilink->new(
                defined $title ? (title => $title, text => $value) : (title => $value));
        } else {
            $self->_write($self->_handle_token($this));
        }
    }
    die "_handle_wikilink() missed a close token\n";
}

sub _handle_external_link {
    my ($self, $tok) = @_;
    my $brackets = $tok->[1];
    my ($url, $suppress_space);
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        my $type = $this->[0];
        if ($type eq 'ExternalLinkSeparator') {
            $url = $self->_pop;
            $suppress_space = $this->[1];
            $self->_push;
        } elsif ($type eq 'ExternalLinkClose') {
            my $value = $self->_pop;
            return Text::MediaWiki::Parser::Node::ExternalLink->new(
                defined $url
                    ? (url => $url, title => $value)
                    : (url => $value),
                brackets       => $brackets,
                suppress_space => $suppress_space ? 1 : 0,
            );
        } else {
            $self->_write($self->_handle_token($this));
        }
    }
    die "_handle_external_link() missed a close token\n";
}

sub _handle_entity {
    my ($self, $tok) = @_;
    my $this = pop @{ $self->{tokens} };
    my $type = $this->[0];
    if ($type eq 'HTMLEntityNumeric') {
        $this = pop @{ $self->{tokens} };
        if ($this->[0] eq 'HTMLEntityHex') {
            my $text = pop @{ $self->{tokens} };
            pop @{ $self->{tokens} };    # Remove HTMLEntityEnd
            return Text::MediaWiki::Parser::Node::HTMLEntity->new(
                value => $text->[1], named => 0, hexadecimal => 1,
                hex_char => $this->[1]);
        }
        pop @{ $self->{tokens} };        # Remove HTMLEntityEnd
        return Text::MediaWiki::Parser::Node::HTMLEntity->new(
            value => $this->[1], named => 0, hexadecimal => 0);
    }
    pop @{ $self->{tokens} };            # Remove HTMLEntityEnd
    return Text::MediaWiki::Parser::Node::HTMLEntity->new(
        value => $this->[1], named => 1, hexadecimal => 0);
}

sub _handle_heading {
    my ($self, $tok) = @_;
    my $level = $tok->[1];
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        if ($this->[0] eq 'HeadingEnd') {
            my $title = $self->_pop;
            return Text::MediaWiki::Parser::Node::Heading->new(
                title => $title, level => $level);
        }
        $self->_write($self->_handle_token($this));
    }
    die "_handle_heading() missed a close token\n";
}

sub _handle_comment {
    my ($self, $tok) = @_;
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        if ($this->[0] eq 'CommentEnd') {
            my $contents = $self->_pop;
            return Text::MediaWiki::Parser::Node::Comment->new(
                contents => $contents->to_str);
        }
        $self->_write($self->_handle_token($this));
    }
    die "_handle_comment() missed a close token\n";
}

sub _handle_attribute {
    my ($self, $start) = @_;
    my ($name, $quotes);
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        my $type = $this->[0];
        if ($type eq 'TagAttrEquals') {
            $name = $self->_pop;
            $self->_push;
        } elsif ($type eq 'TagAttrQuote') {
            $quotes = $this->[1];
        } elsif ($type eq 'TagAttrStart'
            || $type eq 'TagCloseOpen'
            || $type eq 'TagCloseSelfclose') {
            push @{ $self->{tokens} }, $this;
            my ($attr_name, $value);
            if ($name && @{ $name->nodes }) {
                ($attr_name, $value) = ($name, $self->_pop);
            } else {
                ($attr_name, $value) = ($self->_pop, undef);
            }
            return Text::MediaWiki::Parser::Node::Attribute->new(
                name          => $attr_name,
                value         => $value,
                quotes        => $quotes,
                pad_first     => $start->[1],
                pad_before_eq => $start->[2],
                pad_after_eq  => $start->[3],
            );
        } else {
            $self->_write($self->_handle_token($this));
        }
    }
    die "_handle_attribute() missed a close token\n";
}

sub _handle_tag {
    my ($self, $tok) = @_;
    my ($tag, $padding);
    my ($contents, $closing_tag);
    my @attrs;
    my ($self_closing, $implicit) = (0, 0);
    my $wiki_markup = $tok->[1];
    my $invalid     = $tok->[2] || 0;
    my $wiki_style_separator;
    my $closing_wiki_markup = $wiki_markup;

    $self->_push;
    while ( @{ $self->{tokens} } ) {
        my $this = pop @{ $self->{tokens} };
        my $type = $this->[0];
        if ($type eq 'TagAttrStart') {
            push @attrs, $self->_handle_attribute($this);
        } elsif ($type eq 'TagCloseOpen') {
            $wiki_style_separator = $this->[1];
            $padding = $this->[2] // '';
            $tag = $self->_pop;
            $self->_push;
        } elsif ($type eq 'TagOpenClose') {
            $closing_wiki_markup = $this->[1];
            $contents = $self->_pop;
            $self->_push;
        } elsif ($type eq 'TagCloseSelfclose' || $type eq 'TagCloseClose') {
            if ($type eq 'TagCloseSelfclose') {
                $closing_wiki_markup = undef;
                $tag = $self->_pop;
                $self_closing = 1;
                $padding  = $this->[1] // '';
                $implicit = $this->[2] || 0;
            } else {
                $self_closing = 0;
                $closing_tag = $self->_pop;
            }
            return Text::MediaWiki::Parser::Node::Tag->new(
                tag                  => $tag,
                contents             => $contents,
                attrs                => \@attrs,
                wiki_markup          => $wiki_markup,
                self_closing         => $self_closing,
                invalid              => $invalid,
                implicit             => $implicit,
                padding              => $padding,
                closing_tag          => $closing_tag,
                wiki_style_separator => $wiki_style_separator,
                closing_wiki_markup  => $closing_wiki_markup,
            );
        } else {
            $self->_write($self->_handle_token($this));
        }
    }
    die "_handle_tag() missed a close token\n";
}

sub _handle_token {
    my ($self, $tok) = @_;
    my $type = $tok->[0];
    return Text::MediaWiki::Parser::Node::Text->new($tok->[1])
        if $type eq 'Text';
    my $method = $METHOD{$type};
    die "_handle_token() got unexpected $type\n" unless $method;
    return $self->$method($tok);
}

sub build {
    my ($self, $tokenlist) = @_;
    $self->{tokens} = [ reverse @$tokenlist ];
    $self->{stacks} = [];
    $self->_push;
    while ( @{ $self->{tokens} } ) {
        $self->_write($self->_handle_token(pop @{ $self->{tokens} }));
    }
    return $self->_pop;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Builder - Build a node tree from tokens

=head1 SYNOPSIS

    use Text::MediaWiki::Parser::Tokenizer;
    use Text::MediaWiki::Parser::Builder;

    my $tokens = Text::MediaWiki::Parser::Tokenizer->new->tokenize($wikitext);
    my $tree   = Text::MediaWiki::Parser::Builder->new->build($tokens);
    print $tree->to_str;

=head1 DESCRIPTION

Consumes the token list produced by L<Text::MediaWiki::Parser::Tokenizer> and
returns a L<Text::MediaWiki::Parser::Wikicode> tree. Tokens are read from the
end of a reversed list, exactly as in the original implementation, so nested
constructs are closed in the right order.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
