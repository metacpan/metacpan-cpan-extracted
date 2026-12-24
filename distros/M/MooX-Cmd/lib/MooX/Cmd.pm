package MooX::Cmd;
# ABSTRACT: Easy Moo way to build command organized CLI apps
use strict;
use warnings;
our $VERSION = '1.002';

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

    my $execute_return_method_name = $import_options{execute_return_method_name};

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

version 1.002

=head1 SYNOPSIS

  #!/usr/bin/env perl
  # myapp
  package MyApp;
  use Moo;
  use MooX::Cmd;    # always after "use Moo"

  has greeting => ( is => 'ro', default => 'Hello' );

  sub execute {
    my ( $self, $args_ref, $chain_ref ) = @_;
    print "Try: myapp greet NAME\n";
  }

  # myapp greet NAME
  package MyApp::Cmd::Greet;
  use Moo;
  use MooX::Cmd;

  sub execute {
    my ( $self, $args_ref, $chain_ref ) = @_;
    my $app = $chain_ref->[0];    # the chain ends with $self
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

In a real application every package lives in its own file below C<lib/>.

=head1 DESCRIPTION

Eases writing command line utilities with commands, subcommands and
so on. The commands form a tree which is mirrored in the package
structure: the package C<MyApp::Cmd::Greet> is the command C<greet>
of C<MyApp>. On invocation every command along the path through the
tree (from the toplevel command to the most specific one) is
instantiated.

C<use MooX::Cmd> belongs after C<use Moo>.

Each command needs to have an C<execute> function, accepting three
parameters:

=over

=item C<self>

A reference to the specific L<MooX::Cmd> object that is executing.

=item C<args>

An ArrayRef of the arguments after the command word of the most
specific (read: right-most) command, including its options.

=item C<chain>

An ArrayRef of C<MooX::Cmd>s along the tree path, as specified on
the command line.

=back

B<Note that only the execute function of the most specific command is executed.>

The constructor C<new_with_cmd> runs that function itself and keeps what
it returns as an ArrayRef in C<execute_return>.

=head2 L<MooX::Cmd> Attributes

Each command has some attributes set by L<MooX::Cmd> during
initialization:

=over

=item C<command_chain>

Same as C<chain> argument to C<execute>.

=item C<command_name>

The name of the subcommand found below this command, C<undef> for the
most specific command.

=item C<command_commands>

HashRef of the available subcommands: name to package.

=item C<command_args>

ArrayRef of the arguments after the subcommand word, empty for the most
specific command. Use the C<args> parameter of C<execute>.

=item C<command_base>

The base namespace for searching subcommand plugins.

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

=head2 Examples

=head3 A Single Toplevel Command

  #!/usr/bin/env perl
  package MyApp;
  use Moo;
  use MooX::Cmd;

  sub execute {
    my ($self,$args,$chain) = @_;
    printf("%s.execute(\$self,[%s],[%s])\n",
      ref($self),                       # which command is executing?
      join(", ", @$args ),              # what were the arguments?
      join(", ", map { ref } @$chain)   # what's in the command chain?
    );
  }

  package main;
  MyApp->new_with_cmd();

Some sample invocations:

 $ ./MyApp.pl
 MyApp.execute($self,[],[MyApp])

 $./MyApp.pl --opt1
 MyApp.execute($self,[--opt1],[MyApp])

 $ ./MyApp.pl --opt1 arg
 MyApp.execute($self,[--opt1, arg],[MyApp])

=head3 Toplevel Command with Subcommand

  #!/usr/bin/env perl
  # let's define a base class containing our generic execute
  # function to save some typing...
  package CmdBase;
  use Moo;

  sub execute {
    my ($self,$args,$chain) = @_;
    printf("%s.execute(\$self,[%s],[%s])\n",
      ref($self),
      join(", ", @$args ),
      join(", ", map { ref } @$chain)
    );
  }

  package MyApp;
  # toplevel command/app
  use Moo;
  use MooX::Cmd;
  extends 'CmdBase';

  package MyApp::Cmd::frobnicate;
  # can be called via ./MyApp.pl frobnicate
  use Moo;
  use MooX::Cmd;
  extends 'CmdBase';

  package main;
  MyApp->new_with_cmd();

And some sample invocations:

  $ ./MyApp.pl frobnicate
  MyApp::Cmd::frobnicate.execute($self,[],[MyApp, MyApp::Cmd::frobnicate])

As you can see the chain contains our toplevel command object and
then the specific one.

  $ ./MyApp.pl frobnicate arg1
  MyApp::Cmd::frobnicate.execute($self,[arg1],[MyApp, MyApp::Cmd::frobnicate])

Arguments are passed via the C<args> parameter.

  $ ./MyApp.pl some --stuff frobnicate arg1
  MyApp::Cmd::frobnicate.execute($self,[arg1],[MyApp, MyApp::Cmd::frobnicate])

Arguments to commands higher in the tree get ignored if they don't
match a command.

=head3 Access Toplevel Attributes via Chain

  #!/usr/bin/env perl
  package CmdBase;
  use Moo;

  sub execute {
    my ($self,$args,$chain) = @_;
    printf("%s.execute(\$self,[%s],[%s])\n",
      ref($self),
      join(", ", @$args ),
      join(", ", map { ref } @$chain)
    );
  }

  package MyApp;
  use Moo;
  use MooX::Cmd;
  extends 'CmdBase';

  has somevar => ( is => 'ro', default => 'someval' );

  package MyApp::Cmd::frobnicate;
  use Moo;
  use MooX::Cmd;
  extends 'CmdBase';

  around execute => sub {
    my ($orig,$self,$args,$chain) = @_;
    $self->$orig($args,$chain);
    # we can access toplevel attributes via the chain...
    printf("MyApp->somevar = '%s'\n", $chain->[0]->somevar);
  };

  package main;
  MyApp->new_with_cmd();

A sample invocation

  $ ./MyApp.pl some --stuff frobnicate arg1
  MyApp::Cmd::frobnicate.execute($self,[arg1],[MyApp, MyApp::Cmd::frobnicate])
  MyApp->somevar = 'someval'

=head2 L<MooX::Options> integration

To get option parsing, use L<MooX::Options> and declare some options:

  #!/usr/bin/env perl
  package MyApp;
  use Moo;
  use MooX::Cmd;
  use MooX::Options;

  option debug => ( is => 'ro' );

  sub execute {
    my ($self,$args,$chain) = @_;
    print "debugging enabled!\n" if $self->debug;
  }

  package main;
  MyApp->new_with_cmd();

A sample invocation

  $ ./MyApp-Options.pl --debug
  debugging enabled!

B<Note that each command and subcommand has its own options.> They are
written after the command word they belong to and are used to instantiate
that command:

  $ ./MyApp.pl --argformyapp command --argformyappcmdcommand ...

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
