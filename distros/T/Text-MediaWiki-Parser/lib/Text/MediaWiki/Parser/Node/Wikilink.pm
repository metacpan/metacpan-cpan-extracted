package Text::MediaWiki::Parser::Node::Wikilink;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use parent 'Text::MediaWiki::Parser::Node';
use Text::MediaWiki::Parser::Wikicode;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        title => Text::MediaWiki::Parser::Wikicode->coerce($args{title}),
        text  => defined $args{text}
            ? Text::MediaWiki::Parser::Wikicode->coerce($args{text})
            : undef,
    }, $class;
}

sub title {
    my $self = shift;
    $self->{title} = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] )
      if @_;
    return $self->{title};
}

sub text {
    my $self = shift;
    $self->{text} = Text::MediaWiki::Parser::Wikicode->_parse_anything( $_[0] )
      if @_;
    return $self->{text};
}

sub containers {
    my $self = shift;
    my @lists = ($self->{title});
    push @lists, $self->{text} if defined $self->{text};
    return \@lists;
}

sub to_str {
    my $self = shift;
    return '[[' . $self->{title}->to_str . ']]' unless defined $self->{text};
    return '[[' . $self->{title}->to_str . '|' . $self->{text}->to_str . ']]';
}

sub children {
    my $self = shift;
    my @nodes = @{ $self->{title}->nodes };
    push @nodes, @{ $self->{text}->nodes } if defined $self->{text};
    return \@nodes;
}

sub strip_code {
    my $self = shift;
    return $self->{text}->strip_code(@_) if defined $self->{text};
    return $self->{title}->strip_code(@_);
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Wikilink - An internal link

=head1 DESCRIPTION

A link such as C<[[Foo|Bar]]>. Stripping it keeps the display text, or the
title when no display text was given.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
