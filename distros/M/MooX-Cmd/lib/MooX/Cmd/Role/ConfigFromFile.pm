package MooX::Cmd::Role::ConfigFromFile;
# ABSTRACT: MooX::ConfigFromFile support role for MooX::Cmd
use strict;
use warnings;
our $VERSION = '1.003';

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

version 1.003

=head1 SYNOPSIS

F<bin/myapp>:

  #!/usr/bin/env perl
  package MyApp;
  use Moo;
  use MooX::Cmd with_config_from_file => 1;

  has greeting => ( is => 'ro', default => 'Hello' );

  sub execute { print "Try: myapp greet\n" }

  package MyApp::Cmd::Greet;
  use Moo;
  use MooX::Cmd with_config_from_file => 1;

  has name => ( is => 'ro', default => 'nobody' );

  sub execute {
    my ( $self, $args_ref, $chain_ref ) = @_;
    print $chain_ref->[0]->greeting, ', ', $self->name, "!\n";
  }

  package main;
  MyApp->new_with_cmd;

F<etc/myapp.json>:

  { "greeting": "Moin" }

F<etc/myapp-greet.json>:

  { "name": "World" }

On the command line:

  $ perl bin/myapp greet
  Moin, World!

=head1 DESCRIPTION

Extends the config prefixes of L<MooX::ConfigFromFile::Role> with the
command names of the chain, so that each command can have its own
configuration file. It needs L<MooX::ConfigFromFile>.

The option C<with_config_from_file> composes both L<MooX::ConfigFromFile::Role>
and this role into the class; say it in every class that reads a config file.

The keys in a file are the names of attributes. The file names start with the
name of the script, followed by the command words. For a script called C<myapp>:

  myapp               myapp.json
  myapp greet         myapp.json, myapp-greet.json
  myapp greet twice   myapp.json, myapp-greet.json, myapp-greet-twice.json

If several files in one directory set the same attribute, the shorter file name
wins: F<myapp.json> overrides F<myapp-greet.json>. Arguments of the constructor
override all files.

The files are found, for example, in the F<etc> directory next to the directory
of the script. See L<MooX::File::ConfigDir> for the other directories and
L<Config::Any> for the other formats.

=head1 SEE ALSO

L<MooX::Cmd>, L<MooX::ConfigFromFile>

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
