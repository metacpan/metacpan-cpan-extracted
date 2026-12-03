# ABSTRACT: Forgejo Workflow Run Entity
# PODNAME: WWW::Forgejo::Entity::WorkflowRun

use strict;
use warnings;

package WWW::Forgejo::Entity::WorkflowRun;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub id           { shift->data->{id} }
sub title         { shift->data->{title} }
sub prettyref  { shift->data->{prettyref} }
sub commit_sha     { shift->data->{commit_sha} }
sub status       { shift->data->{status} }
sub workflow_id   { shift->data->{workflow_id} }
sub created   { shift->data->{created} }
sub updated   { shift->data->{updated} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::WorkflowRun - Forgejo Workflow Run Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $run = $repo->actions->get_run($run_id);
    print $run->status, "\n";

=head1 DESCRIPTION

Wraps the decoded JSON object of a workflow run as returned by
L<WWW::Forgejo::API::Repo::Actions>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 id

The C<id> field of the workflow run data.

=head2 title

The C<title> field of the workflow run data.

=head2 prettyref

The C<prettyref> field of the workflow run data.

=head2 commit_sha

The C<commit_sha> field of the workflow run data.

=head2 status

The C<status> field of the workflow run data.

=head2 workflow_id

The C<workflow_id> field of the workflow run data.

=head2 created

The C<created> field of the workflow run data.

=head2 updated

The C<updated> field of the workflow run data.

=head2 data_json

Returns L<data|WWW::Forgejo::Entity/data> encoded as a JSON string.

=head1 SEE ALSO

L<WWW::Forgejo::API::Repo::Actions>, L<WWW::Forgejo::Entity>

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
