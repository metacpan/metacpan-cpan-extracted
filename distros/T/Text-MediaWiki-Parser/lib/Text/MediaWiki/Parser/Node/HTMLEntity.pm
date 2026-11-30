package Text::MediaWiki::Parser::Node::HTMLEntity;

# Copyright (C) 2012-2025 Ben Kurtovic <ben.kurtovic@gmail.com>
# Copyright (C) 2026 Valerii Dundukov aka chicagoist <le.legioner@gmail.com>
#
# MIT licensed; see LICENSE in the distribution root.

use strict;
use warnings;
use utf8;

use parent 'Text::MediaWiki::Parser::Node';
use Text::MediaWiki::Parser::Entities qw(%ENTITY);

our $VERSION = '0.003';

sub new {
    my ($class, %args) = @_;
    my $value = defined $args{value} ? "$args{value}" : '';
    my ($named, $hexadecimal);
    if (defined $args{named}) {
        $named       = $args{named}       ? 1 : 0;
        $hexadecimal = $args{hexadecimal} ? 1 : 0;
    } elsif ($value =~ /\A[0-9]+\z/) {
        ($named, $hexadecimal) = (0, 0);
    } elsif ($value =~ /\A[0-9a-fA-F]+\z/) {
        ($named, $hexadecimal) = (0, 1);
    } else {
        ($named, $hexadecimal) = (1, 0);
    }
    return bless {
        value       => $value,
        named       => $named,
        hexadecimal => $hexadecimal,
        hex_char    => defined $args{hex_char} ? "$args{hex_char}" : 'x',
    }, $class;
}

sub value       { $_[0]{value} }
sub named       { $_[0]{named} }
sub hexadecimal { $_[0]{hexadecimal} }
sub hex_char    { $_[0]{hex_char} }

sub to_str {
    my $self = shift;
    return '&' . $self->{value} . ';' if $self->{named};
    return '&#' . $self->{hex_char} . $self->{value} . ';' if $self->{hexadecimal};
    return '&#' . $self->{value} . ';';
}

sub normalize {
    my $self = shift;
    my $codepoint;
    if ($self->{named}) {
        $codepoint = $ENTITY{ $self->{value} };
    } elsif ($self->{hexadecimal}) {
        $codepoint = hex $self->{value};
    } else {
        $codepoint = $self->{value} + 0;
    }
    return undef unless defined $codepoint;
    return chr $codepoint;
}

sub strip_code {
    my ($self, %opts) = @_;
    return $self->normalize if $opts{normalize};
    return $self->to_str;
}

1;

__END__

=head1 NAME

Text::MediaWiki::Parser::Node::HTMLEntity - An HTML character reference

=head1 DESCRIPTION

C<&nbsp;>, C<&#160;> and C<&#xA0;> all refer to the same character. The node
records which spelling was used so that C<to_str> can rebuild it exactly;
C<normalize> returns the character itself.

=head1 LICENSE

MIT. Ported from mwparserfromhell, copyright (C) 2012-2025 Ben Kurtovic.

=cut
