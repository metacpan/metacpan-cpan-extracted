use strict;
use warnings;
package MetaCPAN::Client::Types;
# ABSTRACT: type checking helper class

our $VERSION = '2.045000';

use Type::Library -base;
use Type::Utils -all;
use Types::Standard ();
use Ref::Util qw< is_ref >;

for my $type (
  Types::Standard::Str,
  Types::Standard::Int,
  Types::Standard::ArrayRef,
  Types::Standard::HashRef,
  Types::Standard::Bool,
  Types::Standard::InstanceOf,
  Types::Standard::HasMethods,
) {
  __PACKAGE__->meta->add_type($type);
}

declare 'Time',
  as "Str",
  where { /^[1-9][0-9]*(?:s|m|h)$/ },
  message { "$_ is not in time format (e.g. '5m')" };

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=for :stopwords Sawyer X Mickey Nasriachi Str InstanceOf

=head1 NAME

MetaCPAN::Client::Types - type checking helper class

=head1 VERSION

version 2.045000

=head1 TYPES

=head2 ArrayRef

=head2 Bool

=head2 HashRef

=head2 Int

=head2 Str

=head2 Time

=head2 InstanceOf

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/metacpan/MetaCPAN-Client/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

=over 4

=item *

Sawyer X <xsawyerx@cpan.org>

=item *

Mickey Nasriachi <mickey@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2016 by Sawyer X.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
