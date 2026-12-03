package WWW::Forgejo::Entity::QuotaGroup;
# ABSTRACT: Forgejo QuotaGroup Entity
# PODNAME: WWW::Forgejo::Entity::QuotaGroup

use strict;
use warnings;

use Moo;
extends 'WWW::Forgejo::Entity';
use WWW::Forgejo::Entity::QuotaRule;
use namespace::clean;

our $VERSION = '0.001';


sub name { shift->data->{name} }


sub rules {
    my ($self) = @_;
    my $rules = $self->data->{rules} || [];
    return [
        map { WWW::Forgejo::Entity::QuotaRule->new(client => $self->client, data => $_) } @$rules
    ];
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::QuotaGroup - Forgejo QuotaGroup Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $group = WWW::Forgejo::Entity::QuotaGroup->new(
        client => $forgejo,
        data   => $forgejo->admin->quota->get_group($name)->data,
    );
    print $group->name, "\n";

=head1 DESCRIPTION

A quota group as returned by L<WWW::Forgejo::API::Admin::Quota>. It gives the
name of the group (L</name>) and the quota rules it holds (L</rules>).

The accessors read single fields from L<data|WWW::Forgejo::Entity/data>, which
always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 name

    my $name = $group->name;

The name of the quota group.

=head2 rules

    my $rules = $group->rules;

The quota rules of the group, as an arrayref of
L<WWW::Forgejo::Entity::QuotaRule> objects.

=head1 SEE ALSO

L<WWW::Forgejo::API::Admin::Quota>, L<WWW::Forgejo::Entity::QuotaRule>,
L<WWW::Forgejo::Entity>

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
