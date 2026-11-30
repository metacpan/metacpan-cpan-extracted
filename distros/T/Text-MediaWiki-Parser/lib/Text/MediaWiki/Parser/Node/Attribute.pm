package Text::MediaWiki::Parser::Node::Attribute;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use Text::MediaWiki::Parser::Wikicode;

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    return bless {
        name          => Text::MediaWiki::Parser::Wikicode->coerce($args{name}),
        value         => defined $args{value}
            ? Text::MediaWiki::Parser::Wikicode->coerce($args{value})
            : undef,
        # An explicitly passed undef means the value was written without
        # quotes; only a missing argument falls back to the default.
        quotes => exists $args{quotes}
            ? (defined $args{quotes} ? "$args{quotes}" : undef)
            : '"',
        pad_first     => defined $args{pad_first}     ? "$args{pad_first}"     : '',
        pad_before_eq => defined $args{pad_before_eq} ? "$args{pad_before_eq}" : '',
        pad_after_eq  => defined $args{pad_after_eq}  ? "$args{pad_after_eq}"  : '',
    }, $class;
}

sub name          { $_[0]{name} }
sub value         { $_[0]{value} }
sub quotes        { $_[0]{quotes} }
sub pad_first     { $_[0]{pad_first} }
sub pad_before_eq { $_[0]{pad_before_eq} }
sub pad_after_eq  { $_[0]{pad_after_eq} }

sub containers {
    my $self = shift;
    my @lists = ($self->{name});
    push @lists, $self->{value} if defined $self->{value};
    return \@lists;
}

sub to_str {
    my $self = shift;
    my $result = $self->{pad_first} . $self->{name}->to_str . $self->{pad_before_eq};
    return $result unless defined $self->{value};
    $result .= '=' . $self->{pad_after_eq};
    my $quotes = $self->{quotes};
    return $result . $quotes . $self->{value}->to_str . $quotes if $quotes;
    return $result . $self->{value}->to_str;
}

sub children {
    my $self = shift;
    my @nodes = @{ $self->{name}->nodes };
    push @nodes, @{ $self->{value}->nodes } if defined $self->{value};
    return \@nodes;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::Attribute - An HTML tag attribute

=head1 DESCRIPTION

The C<name="foo"> part of C<< <ref name="foo"> >>. Padding around the name and
the equal sign is kept separately so that the original spacing can be
reproduced exactly.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
