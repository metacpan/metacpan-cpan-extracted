package Text::MediaWiki::Parser::Node::Argument;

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
        name    => Text::MediaWiki::Parser::Wikicode->coerce($args{name}),
        default => defined $args{default}
            ? Text::MediaWiki::Parser::Wikicode->coerce($args{default})
            : undef,
    }, $class;
}

sub name    { $_[0]{name} }
sub default { $_[0]{default} }

sub containers {
    my $self = shift;
    my @lists = ($self->{name});
    push @lists, $self->{default} if defined $self->{default};
    return \@lists;
}

sub to_str {
    my $self = shift;
    my $start = '{{{' . $self->{name}->to_str;
    return $start . '}}}' unless defined $self->{default};
    return $start . '|' . $self->{default}->to_str . '}}}';
}

sub children {
    my $self = shift;
    my @nodes = @{ $self->{name}->nodes };
    push @nodes, @{ $self->{default}->nodes } if defined $self->{default};
    return \@nodes;
}

sub strip_code {
    my $self = shift;
    return undef unless defined $self->{default};
    return $self->{default}->strip_code(@_);
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Argument - A template argument substitution

=head1 DESCRIPTION

An argument such as C<{{{name|default}}}>. Stripping keeps the default value,
or nothing when the argument has none.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
