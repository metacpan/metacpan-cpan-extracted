package API::Docker::Type::Storage;
# ABSTRACT: Information about the storage used by the container
our $VERSION = '0.007';
use API::Docker::Type;
use API::Docker::Type::RootFSStorage;
use namespace::clean;


docker root_fs => 'RootFSStorage', wire => 'RootFS', since => '1.55';


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

API::Docker::Type::Storage - Information about the storage used by the container

=head1 VERSION

version 0.007

=head1 DESCRIPTION

Generated from the C<Storage> definition of C<spec/v1.55.yaml>.

=head2 root_fs

Information about the storage used for the container's root filesystem. See
L<API::Docker::Type::RootFSStorage>. Serialised as C<RootFS> -- spelled out,
because deriving it from the Perl name would produce C<RootFs>.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-api-docker/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
