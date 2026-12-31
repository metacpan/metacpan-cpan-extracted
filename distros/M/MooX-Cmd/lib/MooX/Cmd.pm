package MooX::Cmd;
# ABSTRACT: Easy Moo way to build command organized CLI apps
use strict;
use warnings;
our $VERSION = '1.003';

use Carp qw(croak);
use Package::Stash;

sub import
{
    my (undef, %import_options) = @_;
    my $caller = caller;
    my @caller_isa;
    ## no critic qw(ProhibitNoStrict)
    { no strict 'refs'; @caller_isa = @{"${caller}::ISA"} };

    #don't add this to a role
    #ISA of a role is always empty !
    @caller_isa or return;

    exists $import_options{execute_from_new} or $import_options{execute_from_new} = 1;    # set default until we want other way

    my $stash = Package::Stash->new($caller);
    defined $import_options{execute_return_method_name}
      and $stash->add_symbol('&' . $import_options{execute_return_method_name},
        sub { shift->{$import_options{execute_return_method_name}} });
    defined $import_options{creation_method_name} or $import_options{creation_method_name} = "new_with_cmd";
    $stash->add_symbol('&' . $import_options{creation_method_name}, sub { shift->_initialize_from_cmd(@_); });

    my $apply_modifiers = sub {
        $caller->can('_initialize_from_cmd') and return;
        my $with = $caller->can('with');
        $with->('MooX::Cmd::Role');
        # XXX prove whether it can chained ...
        if ($import_options{with_config_from_file})
        {
            eval { require MooX::ConfigFromFile::Role; 1 }
              or croak "MooX::Cmd option with_config_from_file requires MooX::ConfigFromFile, please install it: $@";
            $with->('MooX::ConfigFromFile::Role');
        }
        $import_options{with_config_from_file} and $with->('MooX::Cmd::Role::ConfigFromFile');
        $import_options{with_abbrev_cmds}      and $with->('MooX::Cmd::Role::AbbrevCmds');
    };
    $apply_modifiers->();

    my %default_modifiers = (
        base                       => '_build_command_base',
        execute_method_name        => '_build_command_execute_method_name',
        execute_return_method_name => '_build_command_execute_return_method_name',
        creation_chain_methods     => '_build_command_creation_chain_methods',
        creation_method_name       => '_build_command_creation_method_name',
        execute_from_new           => '_build_command_execute_from_new',
    );

    my $around;
    foreach my $opt_key (keys %default_modifiers)
    {
        exists $import_options{$opt_key} or next;
        $around or $around = $caller->can('around');
        $around->($default_modifiers{$opt_key} => sub { $import_options{$opt_key} });
    }

    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

MooX::Cmd - Easy Moo way to build command organized CLI apps

=head1 VERSION

version 1.003

=head1 SYNOPSIS

  #!/usr/bin/env perl
  # save as myapp
  package MyApp;
  use Moo;
  use MooX::Cmd;    # always after "use Moo"

  has greeting => ( is => 'ro', default => 'Hello' );

  sub execute { print "Try: myapp greet NAME\n" }

  # myapp greet NAME
  package MyApp::Cmd::Greet;
  use Moo;
  use MooX::Cmd;

  sub execute {
    my ( $self, $args_ref, $chain_ref ) = @_;
    my $app = $chain_ref->[0];    # the chain starts with the application
    print $app->greeting, ", @$args_ref!\n";
  }

  # myapp greet twice NAME
  package MyApp::Cmd::Greet::Cmd::Twice;
  use Moo;
  use MooX::Cmd;

  sub execute {
    my ( $self, $args_ref, $chain_ref ) = @_;
    print $chain_ref->[0]->greeting, ", @$args_ref!\n" for 1 .. 2;
  }

  package main;
  MyApp->new_with_cmd;

And on the command line:

  $ perl myapp
  Try: myapp greet NAME
  $ perl myapp greet World
  Hello, World!
  $ perl myapp greet twice World
  Hello, World!
  Hello, World!

=head1 DESCRIPTION

MooX::Cmd turns a tree of L<Moo> classes into a command line application with
commands, subcommands and so on. The package name is the command name: the
class C<MyApp::Cmd::Greet> is the command C<greet> of C<MyApp>, in lower case.
There is nothing to register.

C<use MooX::Cmd> belongs after C<use Moo>; before it, it does nothing. It adds
the constructor C<new_with_cmd>, which reads C<@ARGV>, creates an object of
every class on the path to the command and runs the last one.

=head2 File layout

One file is enough for a small script. In a larger application every class
lives in its own file, where it is found and loaded when it is called:

  bin/myapp
  lib/MyApp.pm                        # myapp
  lib/MyApp/Cmd/Greet.pm              # myapp greet
  lib/MyApp/Cmd/Greet/Cmd/Twice.pm    # myapp greet twice

Each F<.pm> file holds one package of the L</SYNOPSIS> and ends with C<1;>.
The script F<bin/myapp> only starts the application:

  #!/usr/bin/env perl
  use FindBin qw( $Bin );
  use lib "$Bin/../lib";
  use MyApp;

  MyApp->new_with_cmd;

=head2 How the command is found

The first word in C<@ARGV> which names a subcommand of the application selects
it. The words after it are searched in the same way for a subcommand of that
command. With the application of the L</SYNOPSIS>:

  Command line               Class which runs                 Its arguments
  myapp                      MyApp
  myapp greet World          MyApp::Cmd::Greet                World
  myapp greet twice World    MyApp::Cmd::Greet::Cmd::Twice    World
  myapp grete World          MyApp                            grete World
  myapp foo greet World      MyApp::Cmd::Greet                World

=over

=item *

A word that is no command is not an error. When no command follows it, it
stays an argument of the command it was given to, as C<grete> above. To reject
such words, check the arguments in C<execute>:

  die "Unknown command: $args_ref->[0]\n" if @$args_ref;

=item *

Words before a command word belong to the parent. They are in C<@ARGV> while the
parent is constructed, which is how L<MooX::Options> reads them, and are not
handed to the command, as C<foo> above.

=item *

Command words are found before any option is parsed: an option value which
equals the name of a subcommand, as in C<--file greet>, is read as that
command. Writing C<--file=greet> avoids this.

=back

=head2 The execute method

Each command has an C<execute> method. B<Only the one of the last command on
the command line is called>; the commands before it are created, but not run.
It gets three parameters:

=over

=item C<self>

The object of the command.

=item C<args>

An ArrayRef of the arguments after its command word, including its options.

=item C<chain>

An ArrayRef of the objects along the path, from the application to C<self>.
This is how a command reaches the attributes of its parents.

=back

What it returns is kept as an ArrayRef in C<execute_return> of the application,
the object C<new_with_cmd> returns.

A command class can also be a plain class with a constructor C<new> and an
C<execute> method, without C<use MooX::Cmd>. It then has no subcommands.

=head2 Attributes

These are set in every class with C<use MooX::Cmd>. L<MooX::Cmd::Role>
describes them all, with their defaults.

=over

=item C<command_chain>

Same as the C<chain> argument of C<execute>.

=item C<command_name>

The name of the subcommand found below this command, C<undef> for the last
one.

=item C<command_commands>

HashRef of the available subcommands: name to package.

=item C<command_args>

ArrayRef of the arguments after the subcommand word, empty for the last
command. In C<execute>, use its C<args> parameter instead.

=item C<command_base>

The package below which the subcommands are searched.

=back

=head2 Import Options

  use MooX::Cmd execute_method_name => 'run', base => 'MyApp::Command';

An option applies to the class whose C<use> line names it, so each command
class sets its own.

=over

=item C<base>

Package below which the subcommands of this class are searched. Default:
the class name followed by C<::Cmd>.

=item C<execute_from_new>

Whether the constructor runs the command. Default C<1>. The class of the
selected command decides, so set C<0> in every command class that must not
run by itself; a plain command class, with neither C<use MooX::Cmd> nor
L<MooX::Cmd::Role>, follows the setting of its parent. Then run it yourself:

  my $app = MyApp->new_with_cmd;
  $app->command_chain_end->execute(\@ARGV, $app->command_chain);

C<execute_return> stays C<undef> until the command has run.

=item C<execute_method_name>

Name of the method which runs the command. Default C<execute>.

=item C<execute_return_method_name>

Name under which the return value of the command is kept. An accessor of
that name is added to the class, and C<execute_return> stays C<undef>.
Default C<execute_return>.

=item C<creation_method_name>

Name of the constructor added to the class. Default C<new_with_cmd>.

=item C<creation_chain_methods>

ArrayRef of constructor names, or a single name; the first one the class
has creates the object. Default C<['new_with_options', 'new']>.

=item C<with_config_from_file>

When true, the class reads config files, see
L<MooX::Cmd::Role::ConfigFromFile>. Needs L<MooX::ConfigFromFile>. Off by
default.

=item C<with_abbrev_cmds>

When true, the subcommands of the class can be abbreviated, see
L<MooX::Cmd::Role::AbbrevCmds>. Needs L<Text::Abbrev>. Off by default.

=back

=head2 Options for each command

Add L<MooX::Options> to every class that has options:

  #!/usr/bin/env perl
  package MyApp;
  use Moo;
  use MooX::Cmd;
  use MooX::Options;

  option shout => ( is => 'ro', doc => 'Greet loudly' );

  sub execute { print "Try: myapp greet\n" }

  package MyApp::Cmd::Greet;
  use Moo;
  use MooX::Cmd;
  use MooX::Options;

  option times => ( is => 'ro', format => 'i', default => 1, doc => 'How often' );

  sub execute {
    my ( $self, $args_ref, $chain_ref ) = @_;
    my $text = $chain_ref->[0]->shout ? 'HELLO!' : 'Hello!';
    print "$text\n" for 1 .. $self->times;
  }

  package main;
  MyApp->new_with_cmd;

B<Each command has its own options>, written after its command word:

  $ perl myapp --shout greet --times 2
  HELLO!
  HELLO!

C<myapp --help> lists the options and the subcommands of the application,
C<myapp greet --help> those of C<greet>.

=head2 Testing

L<MooX::Cmd::Tester> runs the application inside a test and returns its output,
return value and exit code:

  use Test::More;
  use MooX::Cmd::Tester;    # before the application, to catch its exit
  use MyApp;

  my $rv = test_cmd_ok( MyApp => [qw( greet World )] );
  is( $rv->stdout, "Hello, World!\n", 'greets' );

  done_testing;

=head1 SEE ALSO

=over

=item L<MooX::Cmd::Role>

The attributes and the builders behind the import options.

=item L<MooX::Cmd::Tester>

Tests for applications.

=item L<MooX::Cmd::Role::AbbrevCmds>, L<MooX::Cmd::Role::ConfigFromFile>

Abbreviated commands and config files.

=item L<Moo>, L<MooX::Options>, L<MooX::ConfigFromFile>

The object system, and the modules for options and config files.

=back

=head1 THANKS

=over

=item Jens Rehsack (rehsack)

Co-maintained MooX::Cmd from 2013 to 2017, major contributions to
MooX::Cmd::Role, MooX::Cmd::Tester and the test suite

=item Lukas Mai (mauke), Toby Inkster (tobyink)

Gave some helpful advice for solving difficult issues

=item Celogeek San

Integration into MooX::Options for better help messages and suit team play

=back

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
