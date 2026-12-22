package API::Docker::Type::PluginInterfaceType;
# ABSTRACT: A plugin interface type in the object form v1.51's swagger declares
our $VERSION = '0.007';
use API::Docker::Type;
use namespace::clean;


docker prefix => Str, required => 1;


docker capability => Str, required => 1;


docker version => Str, required => 1;


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

API::Docker::Type::PluginInterfaceType - A plugin interface type in the object form v1.51's swagger declares

=head1 VERSION

version 0.007

=head1 DESCRIPTION

Generated from the C<PluginInterfaceType> definition of C<spec/v1.51.yaml>,
which the swagger leaves undescribed. Docker's swagger declares the items of
C<Plugin.Config.Interface.Types> as this object in v1.41, v1.44 and v1.51;
v1.55 declares them as strings and drops the definition. Strings are what
the daemon sends -- measured on Docker Engine 29.8.0 (API 1.56), the same
under C</v1.41> and C</v1.51> -- such as C<docker.volumedriver/1.0>, whose
three parts are the three fields below in the order they appear.

No response is read into this class:
L<API::Docker::Type::Plugin::Config::Interface/types> is an array of those
strings. The class stays so that code naming it keeps loading.

=head2 prefix

Undocumented upstream. C<docker> in that example. The swagger lists this
field as required; nothing here enforces that, see
L<API::Docker::Type/C<since> is documentation>.

=head2 capability

Undocumented upstream. C<volumedriver> in that example. The swagger lists
this field as required; nothing here enforces that, see
L<API::Docker::Type/C<since> is documentation>.

=head2 version

Undocumented upstream. C<1.0> in that example. The swagger lists this field
as required; nothing here enforces that, see L<API::Docker::Type/C<since> is
documentation>.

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
