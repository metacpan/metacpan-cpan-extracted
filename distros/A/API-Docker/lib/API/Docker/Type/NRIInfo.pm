package API::Docker::Type::NRIInfo;
# ABSTRACT: Information about the Node Resource Interface (NRI)
our $VERSION = '0.007';
use API::Docker::Type;
use namespace::clean;


docker info => [[Str]], since => '1.55';


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

API::Docker::Type::NRIInfo - Information about the Node Resource Interface (NRI)

=head1 VERSION

version 0.007

=head1 DESCRIPTION

Generated from the C<NRIInfo> definition of C<spec/v1.55.yaml>.

This field is only present if NRI is enabled.

=head2 info

Information about NRI, provided as "label" / "value" pairs.

B<Note>: The information returned in this field, including the formatting of
values and labels, should not be considered stable, and may change without
notice.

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
