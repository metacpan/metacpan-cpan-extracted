package MooX::Cmd::Role::ConfigFromFile;
# ABSTRACT: MooX::ConfigFromFile support role for MooX::Cmd
use strict;
use warnings;
our $VERSION = '1.002';

use Moo::Role;


requires "config_prefixes";

around _build_config_prefixes => sub {
    my $next     = shift;
    my $class    = shift;
    my $params   = shift;
    my $cfg_pfxs = $class->$next($params, @_);

    ref $params->{command_chain} eq "ARRAY"
      and push @{$cfg_pfxs},
      grep { defined $_ } map { $_->command_name } grep { $_->can("command_name") } @{$params->{command_chain}};

    return $cfg_pfxs;
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

MooX::Cmd::Role::ConfigFromFile - MooX::ConfigFromFile support role for MooX::Cmd

=head1 VERSION

version 1.002

=head1 DESCRIPTION

Extends the config prefixes of L<MooX::ConfigFromFile::Role> with the
command names of the chain, so that each command can have its own
configuration file.

Enable via L<MooX::Cmd>:

  package MyApp;
  use Moo;
  use MooX::Cmd with_config_from_file => 1;

This composes both L<MooX::ConfigFromFile::Role> and this role into that
class; say it in every class that reads a config file. For a script called
C<myapp>, the class C<MyApp> reads files like F<myapp.json>, and the command
C<greet> reads F<myapp.json> and F<myapp-greet.json>, for example from the
F<etc> directory next to the directory of the script.

=head1 SEE ALSO

L<MooX::ConfigFromFile>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-moox-cmd/issues>.

=head2 IRC

Join C<#web-simple> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
