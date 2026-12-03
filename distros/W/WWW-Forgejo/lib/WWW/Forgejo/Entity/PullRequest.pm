# ABSTRACT: Forgejo Pull Request Entity
# PODNAME: WWW::Forgejo::Entity::PullRequest

use strict;
use warnings;

package WWW::Forgejo::Entity::PullRequest;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub id           { shift->data->{id} }
sub number       { shift->data->{number} }
sub title        { shift->data->{title} }
sub body         { shift->data->{body} }
sub state        { shift->data->{state} }
sub html_url     { shift->data->{html_url} }
sub user         { shift->data->{user} }
sub head         { shift->data->{head} }
sub base         { shift->data->{base} }
sub merged       { shift->data->{merged} }
sub merged_at    { shift->data->{merged_at} }
sub comments     { shift->data->{comments} }
sub additions    { shift->data->{additions} }
sub deletions    { shift->data->{deletions} }
sub changed_files { shift->data->{changed_files} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::PullRequest - Forgejo Pull Request Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $pr = $repo->pulls->get(1);
    printf "#%d %s (%s)\n", $pr->number, $pr->title, $pr->state;

=head1 DESCRIPTION

Wraps the decoded JSON object of a pull request as returned by
L<WWW::Forgejo::API::Repo::PullRequests>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 id

The C<id> field of the pull request data.

=head2 number

The C<number> field of the pull request data.

=head2 title

The C<title> field of the pull request data.

=head2 body

The C<body> field of the pull request data.

=head2 state

The C<state> field of the pull request data.

=head2 html_url

The C<html_url> field of the pull request data.

=head2 user

The C<user> field of the pull request data.

=head2 head

The C<head> field of the pull request data.

=head2 base

The C<base> field of the pull request data.

=head2 merged

The C<merged> field of the pull request data.

=head2 merged_at

The C<merged_at> field of the pull request data.

=head2 comments

The C<comments> field of the pull request data.

=head2 additions

The C<additions> field of the pull request data.

=head2 deletions

The C<deletions> field of the pull request data.

=head2 changed_files

The C<changed_files> field of the pull request data.

=head2 data_json

Returns L<data|WWW::Forgejo::Entity/data> encoded as a JSON string.

=head1 SEE ALSO

L<WWW::Forgejo::API::Repo::PullRequests>, L<WWW::Forgejo::Entity>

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
