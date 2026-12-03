# ABSTRACT: Forgejo Milestone Entity
# PODNAME: WWW::Forgejo::Entity::Milestone

use strict;
use warnings;

package WWW::Forgejo::Entity::Milestone;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub id          { shift->data->{id} }
sub title       { shift->data->{title} }
sub description { shift->data->{description} }
sub state       { shift->data->{state} }
sub due_on    { shift->data->{due_on} }
sub closed_at   { shift->data->{closed_at} }
sub created_at  { shift->data->{created_at} }
sub updated_at  { shift->data->{updated_at} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::Milestone - Forgejo Milestone Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $milestone = $repo->milestones->get(1);
    print $milestone->title, "\n";

=head1 DESCRIPTION

Wraps the decoded JSON object of a milestone as returned by
L<WWW::Forgejo::API::Repo::Milestones>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 id

The C<id> field of the milestone data.

=head2 title

The C<title> field of the milestone data.

=head2 description

The C<description> field of the milestone data.

=head2 state

The C<state> field of the milestone data.

=head2 due_on

The C<due_on> field of the milestone data.

=head2 closed_at

The C<closed_at> field of the milestone data.

=head2 created_at

The C<created_at> field of the milestone data.

=head2 updated_at

The C<updated_at> field of the milestone data.

=head2 data_json

Returns L<data|WWW::Forgejo::Entity/data> encoded as a JSON string.

=head1 SEE ALSO

L<WWW::Forgejo::API::Repo::Milestones>, L<WWW::Forgejo::Entity>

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
