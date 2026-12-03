# ABSTRACT: Forgejo Repo Wiki API
# PODNAME: WWW::Forgejo::API::Repo::Wiki

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Wiki;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);
has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


# /repos/{owner}/{repo}/... of the repository this controller is bound to.
sub _repo_path {
    my ($self, @path) = @_;
    return join '/', '/repos', escape_component($self->owner), escape_component($self->repo), @path;
}

sub _path_for {
    my ($self, @path) = @_;
    return $self->_repo_path('wiki', @path);
}


sub list_pages {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for('pages'), params => \%params);
    return [@$data];
}


sub get_page {
    my ($self, $page_name) = @_;
    return $self->client->get($self->_path_for('page', escape_component($page_name)));
}


sub create_page {
    my ($self, %params) = @_;
    return $self->client->post($self->_path_for('new'), \%params);
}


sub edit_page {
    my ($self, $page_name, %params) = @_;

    my $body = { %params };
    # Without a title Forgejo (15) renames the page to "unnamed". The
    # name the caller addresses the page by is the title it wants.
    $body->{title} = $page_name
        unless defined $body->{title} && length $body->{title};

    return $self->client->patch($self->_path_for('page', escape_component($page_name)), $body);
}


sub delete_page {
    my ($self, $page_name) = @_;
    $self->client->delete($self->_path_for('page', escape_component($page_name)));
    return;
}


sub revisions {
    my ($self, $page_name, %params) = @_;
    my $data = $self->client->get(
        $self->_path_for('revisions', escape_component($page_name)), params => \%params);
    return [@$data];
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Wiki - Forgejo Repo Wiki API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $pages = $repo->wiki->list_pages;

    my $page = $repo->wiki->get_page('Home');

    $page = $repo->wiki->create_page(
        title          => 'Page Title',
        content_base64 => $base64_encoded_markdown,
        message        => 'Add wiki page',
    );

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/wiki> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/wiki>, which binds it to
that repository; every method then addresses that repository.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list_pages

    my $pages = $repo->wiki->list_pages;

List the wiki pages, as plain structures with the metadata of each page (not
its content), in an arrayref. Named arguments are sent as the query string.

=head2 get_page

    my $page = $repo->wiki->get_page($page_name);

Get a wiki page by name, including its base64 encoded content. The name is the
C<sub_url> of the page (C<Page-Title> for the title C<Page Title>).

=head2 create_page

    my $page = $repo->wiki->create_page(
        title          => 'Page Title',
        content_base64 => $base64_encoded_markdown,
        message        => 'Add wiki page',
    );

Create a wiki page. The content is given base64 encoded as C<content_base64>.
The named arguments are sent as the JSON body.

=head2 edit_page

    my $page = $repo->wiki->edit_page($page_name,
        title          => 'Page Title',
        content_base64 => $base64_encoded_markdown,
    );

Edit a wiki page; takes the same fields as L</create_page>. Without a
C<title> the page is titled with the name it is addressed by, C<$page_name>:
Forgejo (15) renames a page that is edited without a title to C<unnamed>. The
named arguments are sent as the JSON body.

=head2 delete_page

    $repo->wiki->delete_page($page_name);

Delete a wiki page.

=head2 revisions

    my $revisions = $repo->wiki->revisions('Page-Title');

List the revisions of a wiki page
(C<GET /repos/{owner}/{repo}/wiki/revisions/{pageName}>). The name of the page
is the C<sub_url> of the page, as in L</get_page>. Named arguments are sent as
the query string; C<page> names the page of the list.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo>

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
