package WWW::Forgejo::Entity::QuotaRule;
# ABSTRACT: Forgejo QuotaRule Entity
# PODNAME: WWW::Forgejo::Entity::QuotaRule

use Moo;
extends 'WWW::Forgejo::Entity';
use namespace::clean;

our $VERSION = '0.001';

sub name     { shift->data->{name} }
sub limit    { shift->data->{limit} }
sub subjects { shift->data->{subjects} }

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::QuotaRule - Forgejo QuotaRule Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $rule = WWW::Forgejo::Entity::QuotaRule->new(
        client => $forgejo,
        data   => $forgejo->admin->quota->get_rule($name)->data,
    );
    print $rule->name, "\n";

=head1 DESCRIPTION

A quota rule as returned by L<WWW::Forgejo::API::Admin::Quota>. It gives the
name of the rule (L</name>), the limit it sets (L</limit>) and the subjects it
applies to (L</subjects>).

The accessors read single fields from L<data|WWW::Forgejo::Entity/data>, which
always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 name

The rule's name.

=head2 limit

The limit the rule sets.

=head2 subjects

Arrayref of the subjects the limit applies to.

=head1 SEE ALSO

L<WWW::Forgejo::API::Admin::Quota>, L<WWW::Forgejo::Entity>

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
