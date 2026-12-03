# ABSTRACT: Forgejo Branch Protection Entity
# PODNAME: WWW::Forgejo::Entity::BranchProtection

use strict;
use warnings;

package WWW::Forgejo::Entity::BranchProtection;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub branch_name { shift->data->{branch_name} }
sub rule_name { shift->data->{rule_name} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::BranchProtection - Forgejo Branch Protection Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $protection = $repo->branch_protections->get('main');
    print $protection->rule_name, "\n";

=head1 DESCRIPTION

Wraps the decoded JSON object of a branch protection as returned by
L<WWW::Forgejo::API::Repo::BranchProtections>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 branch_name

The C<branch_name> field of the branch protection data. Deprecated by Forgejo
in favour of C<rule_name>; it is empty for a rule that is a pattern
(C<release/*>).

=head2 rule_name

The C<rule_name> field of the branch protection data: the branch name or
pattern the rule applies to.

=head2 data_json

Returns L<data|WWW::Forgejo::Entity/data> encoded as a JSON string.

=head1 SEE ALSO

L<WWW::Forgejo::API::Repo::BranchProtections>, L<WWW::Forgejo::Entity>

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
