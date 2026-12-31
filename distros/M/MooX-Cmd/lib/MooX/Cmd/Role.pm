package MooX::Cmd::Role;
# ABSTRACT: The role behind MooX::Cmd commands
use strict;
use warnings;
our $VERSION = '1.003';

use Moo::Role;

use Carp;
use Module::Runtime qw/ use_module /;
use Module::Pluggable::Object;

use List::MoreUtils qw/first_index first_result/;
use Scalar::Util    qw/blessed/;
use Params::Util    qw/_ARRAY/;


has 'command_args' => (is => "ro");


has 'command_chain' => (is => "ro");


has 'command_chain_end' => (is => "lazy");

sub _build_command_chain_end { $_[0]->command_chain->[-1] }


has 'command_name' => (is => "ro");


has 'command_commands' => (is => "lazy");

sub _build_command_commands
{
    my ($class, $params) = @_;
    # called on the class by the constructor, on the object by the lazy attribute
    defined $params->{command_base}
      or $params->{command_base} = blessed $class ? $class->command_base : $class->_build_command_base($params);
    my $base = $params->{command_base};

    # I have no clue why 'only' and 'except' seems to not fulfill what I need or are bugged in M::P - Getty
    my @cmd_plugins = grep {
        my $plug_class = _mkcommand($_, $base);
        index($plug_class, ":") == -1;
    } Module::Pluggable::Object->new(
        search_path => $base,
        require     => 0,
    )->plugins;

    my %cmds = map { _mkcommand($_, $base) => $_ } @cmd_plugins;
    scalar keys %cmds == scalar @cmd_plugins
      or croak "Can't compute unambiguous list of commands from '" . join("', '", @cmd_plugins) . "'";

    \%cmds;
}


has command_base => (is => "lazy");

sub _build_command_base { (blessed $_[0] || $_[0]) . '::Cmd'; }


has command_execute_method_name => (is => "lazy");

sub _build_command_execute_method_name { "execute" }


has command_execute_return_method_name => (is => "lazy");

sub _build_command_execute_return_method_name { "execute_return" }


has command_creation_method_name => (is => "lazy");

sub _build_command_creation_method_name { "new_with_cmd" }


has command_creation_chain_methods => (is => "lazy");

sub _build_command_creation_chain_methods { ['new_with_options', 'new'] }


has command_execute_from_new => (is => "lazy");

sub _build_command_execute_from_new { 0 }


sub new_with_cmd { goto &_initialize_from_cmd; }

sub _mkcommand
{
    my ($package, $base) = @_;
    my $bwc     = "${base}::";
    my $len_bwc = length($bwc);
    index($package, $bwc) == 0 and substr($package, 0, $len_bwc, "");
    lc($package);
}

my @private_init_params =
  qw(command_base command_execute_method_name command_execute_return_method_name command_creation_chain_methods);

my $required_method = sub {
    my ($tgt, $method) = @_;
    $tgt->can($method) or croak("You need an '$method' in " . (blessed $tgt || $tgt));
};

my $call_required_method = sub {
    my ($tgt, $method, @args) = @_;
    my $m = $required_method->($tgt, $method);
    return $m->($tgt, @args);
};

my $call_optional_method = sub {
    my ($tgt, $method, @args) = @_;
    my $m = $tgt->can($method) or return;
    return $m->($tgt, @args);
};

my $call_indirect_method = sub {
    my ($tgt, $name_getter, @args) = @_;
    my $g = $call_required_method->($tgt, $name_getter);
    my $m = $required_method->($tgt, $g);
    return $m->($tgt, @args);
};

# the name of the parent, for a command class which has none of its own
my $ask_for_method_name = sub {
    my ($class, $cmd, $params) = @_;
    my ($name, $error);
    {
        local $@ = q{};
        eval { $name = $class->_build_command_execute_method_name($params); 1 } or $error = $@;
    }
    return $name unless defined $error;
    croak($error) if ref $error;
    chomp $error;
    croak(  "Can't ask $class for the execute method name of $cmd before it is constructed: "
          . "set it with 'use MooX::Cmd execute_method_name => ...', or with a "
          . "_build_command_execute_method_name which works on the class. The builder died: $error");
};

## no critic qw(ProhibitExcessComplexity)
sub _initialize_from_cmd
{
    my ($class, %params) = @_;

    my @args = @ARGV;

    my (@used_args, $cmd, $cmd_name, $cmd_name_index);

    my %cmd_create_params = %params;
    delete @cmd_create_params{qw(command_commands), @private_init_params};

    defined $params{command_commands} or $params{command_commands} = $class->_build_command_commands(\%params);
    if (($cmd_name_index = first_index { $cmd = $params{command_commands}->{$_} } @args) >= 0)
    {
        @used_args = splice @args, 0, $cmd_name_index;
        shift @args;    # be careful about relics
        defined $params{command_base} or $params{command_base} = $class->_build_command_base(\%params);
        $cmd_name = _mkcommand($cmd, $params{command_base});

        use_module($cmd);
        defined $cmd_create_params{command_execute_method_name}
          or $cmd_create_params{command_execute_method_name} =
          $call_optional_method->($cmd, "_build_command_execute_method_name", \%cmd_create_params);
        defined $cmd_create_params{command_execute_method_name}
          or $cmd_create_params{command_execute_method_name} = "execute";
        my $method = $cmd_create_params{command_execute_method_name};
        # a class which has no say of its own and no execute either runs under
        # the method of its parent; asked of the class, the parent does not exist yet
        if (!$cmd->can("_build_command_execute_method_name") && !$cmd->can($method))
        {
            $method = $params{command_execute_method_name} || $ask_for_method_name->($class, $cmd, \%params);
            $cmd->can($method)
              or croak("You need an '$method' in $cmd: add that method, or set another name in $class "
                  . "with 'use MooX::Cmd execute_method_name => ...'");
        }
        $required_method->($cmd, $method);
    }
    else
    {
        @used_args = @args;
        @args      = ();
    }

    defined $params{command_creation_chain_methods}
      or $params{command_creation_chain_methods} = $class->_build_command_creation_chain_methods(\%params);
    my @creation_chain =
      _ARRAY($params{command_creation_chain_methods})
      ? @{$params{command_creation_chain_methods}}
      : ($params{command_creation_chain_methods});
    (my $creation_method = first_result { defined $_ and $class->can($_) } @creation_chain)
      or croak "Can't find a creation method on $class";

    ## no critic qw(RequireLocalizedPunctuationVars)
    @ARGV                 = @used_args;
    $params{command_args} = [@args];
    $params{command_name} = $cmd_name;
    defined $params{command_chain} or $params{command_chain} = [];
    my $self = $creation_method->($class, %params);
    push @{$self->command_chain}, $self;

    if ($cmd)
    {
        @ARGV = @args;
        my ($creation_method, $creation_method_name, $cmd_plugin);
        $cmd->can("_build_command_creation_method_name")
          and $creation_method_name = $cmd->_build_command_creation_method_name(\%params);
        $creation_method_name and $creation_method = $cmd->can($creation_method_name);
        if ($creation_method)
        {
            @cmd_create_params{qw(command_chain)} = @$self{qw(command_chain)};
            $cmd_plugin = $creation_method->($cmd, %cmd_create_params);
            my $return = $call_indirect_method->($cmd_plugin, "command_execute_return_method_name");
            $return and $self->{$self->command_execute_return_method_name} = [@$return];
        }
        else
        {
            ($creation_method = first_result { defined $_ and $cmd->can($_) } @creation_chain)
              or croak "Can't find a creation method on " . $cmd;
            $cmd_plugin = $creation_method->($cmd);
            push @{$self->command_chain}, $cmd_plugin;

            my $cemn     = $cmd_plugin->can("command_execute_method_name");
            my $exec_fun = $cemn ? $cemn->($cmd_plugin) : $self->command_execute_method_name();
            # a plain class follows its parent, a class with the role decides itself
            my $decider = $cmd_plugin->can("command_execute_from_new") ? $cmd_plugin : $self;
            $decider->command_execute_from_new
              and $self->{$self->command_execute_return_method_name} =
              [$call_required_method->($cmd_plugin, $exec_fun, \@ARGV, $self->command_chain)];
        }
    }
    else
    {
        $self->command_execute_from_new
          and $self->{$self->command_execute_return_method_name} =
          [$call_indirect_method->($self, "command_execute_method_name", \@ARGV, $self->command_chain)];
    }

    return $self;
}


# XXX should be an r/w attribute - can be renamed on loading ...
sub execute_return { $_[0]->{execute_return} }


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

MooX::Cmd::Role - The role behind MooX::Cmd commands

=head1 VERSION

version 1.003

=head1 SYNOPSIS

  package MyApp;
  use Moo;
  with 'MooX::Cmd::Role';

  sub _build_command_base                { 'MyApp::Command' }
  sub _build_command_execute_method_name { 'run' }

  sub run { print "Try: myapp greet NAME\n" }

  package MyApp::Command::Greet;
  use Moo;
  with 'MooX::Cmd::Role';

  sub _build_command_execute_method_name { 'run' }

  sub run {
    my ( $self, $args_ref, $chain_ref ) = @_;
    print "Hello, @$args_ref!\n";
  }

  package main;
  my $app = MyApp->new_with_cmd;
  $app->command_chain_end->run( \@ARGV, $app->command_chain );

Saved as C<myapp>:

  $ perl myapp greet World
  Hello, World!

=head1 DESCRIPTION

MooX::Cmd::Role does the work of L<MooX::Cmd>: it finds the command classes,
builds the chain of command objects for the words in C<@ARGV> and calls
C<execute> on the last one. Most applications say C<use MooX::Cmd> and set its
L<import options|MooX::Cmd/Import Options>; compose the role yourself to
override the builders instead.

Used directly, it does not execute from the constructor unless
C<_build_command_execute_from_new> returns true:

  sub _build_command_execute_from_new { 1 }

=head2 Overriding the builders

Each attribute with a default takes it from a method named C<_build_> and the
name of the attribute. The import options of L<MooX::Cmd> wrap the same
methods. A value can also be given to L</new_with_cmd> or to C<new>.

In a class with C<use MooX::Cmd>, wrap a builder instead of defining it, as the
role is already composed when Perl compiles the method:

  around _build_command_commands => sub { { greet => 'MyApp::Cmd::Greet' } };

L</new_with_cmd> needs some of the values before the object exists and then
calls the builder B<on the class>, with a HashRef of the arguments given so far:

=over

=item *

C<_build_command_base>, C<_build_command_commands> and
C<_build_command_creation_chain_methods>

=item *

C<_build_command_creation_method_name> and C<_build_command_execute_method_name>
of the selected command class. C<_build_command_execute_method_name> of its
parent is asked as well when a plain command class has no C<execute>.

=back

Such a builder must not read attributes of the object. It must work on an
object too, as the attribute of an object which did not get the value calls it
there.

=head1 ATTRIBUTES

=head2 command_args

ARRAY-REF of the arguments after the matched subcommand word, empty if there is
none. Set by L</new_with_cmd>.

=head2 command_chain

ARRAY-REF of the command objects, the application first, the most specific
command last; all of them share it. Set by L</new_with_cmd>.

=head2 command_chain_end

The most specific command object: the last element of L</command_chain>.

=head2 command_name

The name of the matched subcommand as plain string, C<undef> for the most
specific command. Set by L</new_with_cmd>.

=head2 command_commands

HASH-REF of the subcommands: name to package. Default: the packages directly
below L</command_base>, named by the rest of the package name in lower case. Two
packages with the same name are an error.

Override C<_build_command_commands> to list the commands yourself:

  sub _build_command_commands { { greet => 'MyApp::Cmd::Greet' } }

=head2 command_base

STRING package below which subcommands are searched. Default: the class name
followed by C<::Cmd>. Change it with C<_build_command_base> or the import option
C<base>.

=head2 command_execute_method_name

STRING name of the method to invoke to execute a command. Default C<execute>.
Change it with C<_build_command_execute_method_name> or the import option
C<execute_method_name>.

=head2 command_execute_return_method_name

STRING name under which the return value of the command is stored in the object.
Default C<execute_return>. Change it with
C<_build_command_execute_return_method_name> or the import option
C<execute_return_method_name>, which also adds an accessor of that name.

=head2 command_creation_method_name

STRING name of the constructor which a parent calls to create this command.
Default C<new_with_cmd>. Change it with C<_build_command_creation_method_name>
or the import option C<creation_method_name>, which also adds that constructor.

=head2 command_creation_chain_methods

ARRAY-REF of constructor names, or a single name; the first one the class has
creates the object. Default C<['new_with_options', 'new']>. Change it with
C<_build_command_creation_chain_methods> or the import option
C<creation_chain_methods>.

=head2 command_execute_from_new

BOOL whether L</new_with_cmd> runs the method L</command_execute_method_name> of
the command. Default false; with C<use MooX::Cmd> it is true. Change it with
C<_build_command_execute_from_new> or the import option C<execute_from_new>.

The class of the selected command decides. A plain command class, without this
role, follows its parent.

=head1 METHODS

=head2 new_with_cmd

  my $app = MyApp->new_with_cmd;
  my $app = MyApp->new_with_cmd( command_base => 'MyApp::Command' );

Searches C<@ARGV> for commands, builds the command chain and returns the object
of the class it is called on. If L</command_execute_from_new> is true, it also
runs the command. Afterwards C<@ARGV> holds the arguments of the command.

Named arguments are handed to the constructor of the class. The command classes
with this role get them as well, except for C<command_base>, C<command_commands>,
C<command_creation_chain_methods>, C<command_execute_method_name> and
C<command_execute_return_method_name>.

Dies when the class has none of the L</command_creation_chain_methods>, when the
command has no method to execute, or when two packages give the same command
name.

=head2 execute_return

  my $values = $app->execute_return;

ARRAY-REF of what the command returned, C<undef> if it has not run or if
L</command_execute_return_method_name> is another name.

=head1 SEE ALSO

L<MooX::Cmd>, L<MooX::Cmd::Tester>, L<MooX::Cmd::Role::AbbrevCmds>,
L<MooX::Cmd::Role::ConfigFromFile>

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
