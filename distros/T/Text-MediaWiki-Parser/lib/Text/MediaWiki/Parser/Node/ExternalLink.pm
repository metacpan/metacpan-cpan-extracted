package Text::MediaWiki::Parser::Node::ExternalLink;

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
        url   => Text::MediaWiki::Parser::Wikicode->coerce($args{url}),
        title => defined $args{title}
            ? Text::MediaWiki::Parser::Wikicode->coerce($args{title})
            : undef,
        brackets       => $args{brackets} ? 1 : 0,
        suppress_space => $args{suppress_space} ? 1 : 0,
    }, $class;
}

sub url    { $_[0]{url} }
sub title  { $_[0]{title} }
sub brackets { $_[0]{brackets} }
sub suppress_space { $_[0]{suppress_space} }

sub containers {
    my $self = shift;
    my @lists = ($self->{url});
    push @lists, $self->{title} if defined $self->{title};
    return \@lists;
}

sub to_str {
    my $self = shift;
    unless ($self->{brackets}) {
        return $self->{url}->to_str;
    }
    if (defined $self->{title}) {
        my $space = $self->{suppress_space} ? '' : ' ';
        return '[' . $self->{url}->to_str . $space . $self->{title}->to_str . ']';
    }
    return '[' . $self->{url}->to_str . ']';
}

sub children {
    my $self = shift;
    my @nodes = @{ $self->{url}->nodes };
    push @nodes, @{ $self->{title}->nodes } if defined $self->{title};
    return \@nodes;
}

sub strip_code {
    my $self = shift;
    unless ($self->{brackets}) {
        return $self->{url}->strip_code(@_);
    }
    return undef unless defined $self->{title};
    return undef unless length $self->{title}->to_str;
    return $self->{title}->strip_code(@_);
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::ExternalLink - A link to another site

=head1 DESCRIPTION

Either a bracketed link with an optional title, C<[http://example.com Title]>,
or a bare URL. Stripping keeps the title of a bracketed link and the URL of a
bare one.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
