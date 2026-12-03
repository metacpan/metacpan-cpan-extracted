package WWW::Forgejo::Entity;
# ABSTRACT: Base entity class for Forgejo objects
# PODNAME: WWW::Forgejo::Entity

use Moo;
use Carp qw(croak);
use namespace::clean;

our $VERSION = '0.001';


has client => (
    is       => 'ro',
    required => 1,
);


has data => (
    is      => 'ro',
    default => sub { {} },
);


sub update {
    my ($self, %params) = @_;
    croak "update not implemented for " . ref $self;
}


sub delete {
    my ($self) = @_;
    croak "delete not implemented for " . ref $self;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity - Base entity class for Forgejo objects

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $team = WWW::Forgejo::Entity::Team->new(
        client => $forgejo,
        data   => { id => 1, name => 'devs' },
    );

    print $team->name, "\n";             # an accessor of the subclass
    print $team->data->{id}, "\n";       # the complete decoded structure

=head1 DESCRIPTION

Base class of the C<WWW::Forgejo::Entity::*> classes. An entity is a thin
object around one decoded JSON object of the API: L</data> holds the complete
structure, the subclasses add accessors for commonly used fields and, where it
makes sense, methods that act on the object.

=head2 client

The L<WWW::Forgejo> client this object came from. Required.

=head2 data

Hashref with the decoded JSON object as returned by the API. Defaults to an
empty hashref.

=head2 update

    $entity->update(%params);

Update the object on the server. The base class only croaks with
C<update not implemented for ...>; entity classes that support it (for example
L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::Org> and
L<WWW::Forgejo::Entity::Team>) override it.

=head2 delete

    $entity->delete;

Delete the object on the server. As with L</update>, the base class only croaks
and the entity classes that support it override it.

=head1 SEE ALSO

L<WWW::Forgejo>, L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::Org>,
L<WWW::Forgejo::Entity::Team>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-forgejo/issues>.

=head2 IRC

Join C<#kubernetes> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
