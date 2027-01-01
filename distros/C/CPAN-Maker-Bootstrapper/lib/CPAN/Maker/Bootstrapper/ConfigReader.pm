package CPAN::Maker::Bootstrapper::ConfigReader;

use strict;
use warnings;

use Config::Tiny;
use File::HomeDir;

use parent qw(Class::Accessor::Fast);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(config config_file));

########################################################################
sub new {
########################################################################
  my ( $class, $file ) = @_;

  my $gitconfig  = File::HomeDir->my_home . '/.gitconfig';
  my @candidates = ( $file, $ENV{CPAN_MAKER_CONFIG}, '.cpan-makerrc', '.git/config', $gitconfig, );

  my $explicit = defined $file ? $file : $ENV{CPAN_MAKER_CONFIG};

  if ( defined $explicit && !-f $explicit ) {
    die sprintf "Configuration file does not exist: %s\n", $explicit;
  }

  ($file) = grep { defined $_ && -f $_ } @candidates;

  die "ERROR: no configuration file\n"
    if !$file || !-e $file;

  my $config = Config::Tiny->read($file)
    or die "ERROR: Could not read $file: " . Config::Tiny->errstr . "\n";

  if ( $file ne $gitconfig && -f $gitconfig ) {
    my $git = Config::Tiny->read($gitconfig);

    if ( $git && $git->{user} ) {
      $config->{user} //= {};

      $config->{user}{name}  //= $git->{user}{name};
      $config->{user}{email} //= $git->{user}{email};
    }
  }

  my $self = $class->SUPER::new( { config => $config, config_file => $file } );

  return $self;
}

########################################################################
sub new_empty {
########################################################################
  my ($class) = @_;

  return $class->SUPER::new( { config => {} } );
}

########################################################################
sub get_value {
########################################################################
  my ( $self, $section, $parameter ) = @_;

  return $self->get_config->{$section}->{$parameter};
}

########################################################################
sub user_name {
########################################################################
  my ($self) = @_;

  return $self->get_value( 'user', 'name' );
}

########################################################################
sub user_github {
########################################################################
  my ($self) = @_;
  return $self->get_value( 'user', 'github' );
}

########################################################################
sub user_email {
########################################################################
  my ($self) = @_;
  return $self->get_value( 'user', 'email' );
}

########################################################################
sub cpan_maker_basedir {
########################################################################
  my ($self) = @_;

  return $self->get_value( 'cpan-maker', 'basedir' );
}

########################################################################
sub cpan_maker_resources {
########################################################################
  my ($self) = @_;

  return $self->get_value( 'cpan-maker', 'resources' );
}

########################################################################
sub cpan_maker_perltidyrc {
########################################################################
  my ($self) = @_;

  return $self->get_value( 'cpan-maker', 'perltidyrc' );
}

########################################################################
sub cpan_maker_perlcriticrc {
########################################################################
  my ($self) = @_;

  return $self->get_value( 'cpan-maker', 'perlcriticrc' );
}

########################################################################
sub cpan_maker_syntax_checking {
########################################################################
  my ($self) = @_;

  return $self->get_value( 'cpan-maker', 'syntax-checking' );
}

1;

__END__

=pod

=encoding utf8

=head1 NAME

CPAN::Maker::Bootstrapper::ConfigReader - Read CPAN::Maker configuration from an INI file

=head1 SYNOPSIS

  use CPAN::Maker::Bootstrapper::ConfigReader;

  # Automatically discover a configuration file
  my $reader = CPAN::Maker::Bootstrapper::ConfigReader->new;

  # Specify a configuration file explicitly
  my $reader = CPAN::Maker::Bootstrapper::ConfigReader->new('/path/to/.cpan-makerrc');

  # Or select a file through the environment
  $ENV{CPAN_MAKER_CONFIG} = '/path/to/settings.ini';
  my $reader = CPAN::Maker::Bootstrapper::ConfigReader->new;

  print $reader->user_name;
  print $reader->cpan_maker_basedir;

=head1 DESCRIPTION

=head1 DESCRIPTION

C<CPAN::Maker::Bootstrapper::ConfigReader> reads INI-format
configuration files used by C<CPAN::Maker::Bootstrapper>.

Configuration can be supplied explicitly, selected through the
C<CPAN_MAKER_CONFIG> environment variable, or discovered automatically
from conventional project and Git configuration files.

When the selected configuration file does not provide a user's name
or email address, the reader attempts to obtain the missing values
from F<~/.gitconfig>. Values explicitly defined in the selected file
take precedence over those from the user's Git configuration.

See L</CONFIGURATION FILE> for the supported settings and L</new>
for the configuration file discovery order.

=head1 CONFIGURATION FILE

The configuration file uses standard INI format as read by
L<Config::Tiny>. The following sections and keys are recognized:

=head2 [user]

  [user]
      name   = First Last
      email  = you@example.com
      github = your-github-username

=over 4

=item C<name>

Your full name. Used to populate the author field in generated module
stubs and F<buildspec.yml>.

=item C<email>

Your email address. Used in generated module stubs, F<buildspec.yml>,
and the bugtracker C<mailto> field when C<--resources github> is
specified.

=item C<github>

Your GitHub username. Used to construct repository, homepage, and
bugtracker URLs when C<--resources github> is specified.

=back

=head2 [cpan-maker]

  [cpan-maker]
      basedir            = /home/you/git
      resources          = github
      syntax-checking    = on
      perltidyrc         = /home/you/.perltidyrc
      perlcriticrc       = /home/you/.perlcriticrc

=over 4

=item C<basedir>

The directory in which new projects are created. Equivalent to passing
C<--basedir> on the command line.

=item C<resources>

Controls generation of the F<resources> file. Currently only C<github>
is supported. Equivalent to passing C<--resources github> on the
command line.

=item C<syntax-checking>

Set to C<on> to enable Perl syntax checking during the build via
C<perl -wc> in the C<%.pm> and C<%.pl> pattern rules. See
L<CPAN::Maker::Bootstrapper/CUSTOM BUILD TARGETS> for details.

=item C<perltidyrc>

Path to a F<.perltidyrc> configuration file. When set, enables
C<perltidy> checking in the build system pattern rules.

=item C<perlcriticrc>

Path to a F<.perlcriticrc> configuration file. When set, enables
C<perlcritic> checking in the build system pattern rules.

=back

=head2 Extension Configuration

Extensions may define additional INI sections containing their own
configuration settings. These sections are available through
C<get_value()> and are also used by Bootstrapper to initialize
extension option accessors.

See L<CPAN::Maker::Bootstrapper/Extension Configuration> for details
of extension configuration and option precedence.

=head1 METHODS

=head2 new

  my $reader = CPAN::Maker::Bootstrapper::ConfigReader->new;
  my $reader = CPAN::Maker::Bootstrapper::ConfigReader->new($file);

Creates a new C<ConfigReader> instance. The configuration file is
resolved in the following order:

=over 4

=item 1. The C<$file> argument, if provided

=item 2. The C<CPAN_MAKER_CONFIG> environment variable

=item 3. F<.cpan-makerrc> in the current directory

=item 4. F<.git/config> in the current directory

=item 5. F<~/.gitconfig>

=back

The first existing file is selected. If C<$file> or
C<CPAN_MAKER_CONFIG> explicitly specifies a nonexistent file, the
constructor throws an exception rather than trying another candidate.

The constructor also throws an exception if no configuration file
can be found or the selected file cannot be read.

When the selected file is not F<~/.gitconfig>, missing C<name> and
C<email> settings in its C<[user]> section are populated from
F<~/.gitconfig>, when available.

=head2 new_empty

  my $reader = CPAN::Maker::Bootstrapper::ConfigReader->new_empty;

Creates a C<ConfigReader> that has no settings, for use when there is no
configuration file.

=head2 get_value

  my $val = $reader->get_value($section, $key);

Low-level accessor for any section and key in the config file. Useful
for reading project-specific keys beyond those C<ConfigReader> knows
about.

=head2 user_name

Returns C<name> from the C<[user]> section.

=head2 user_email

Returns C<email> from the C<[user]> section.

=head2 user_github

Returns C<github> from the C<[user]> section.

=head2 cpan_maker_basedir

Returns C<basedir> from the C<[cpan-maker]> section.

=head2 cpan_maker_perltidyrc

Returns C<perltidyrc> from the C<[cpan-maker]> section.

=head2 cpan_maker_perlcriticrc

Returns C<perlcriticrc> from the C<[cpan-maker]> section.

=head2 cpan_maker_resources

Returns C<resources> from the C<[cpan-maker]> section.

=head2 cpan_maker_syntax_checking

Returns C<syntax-checking> from the C<[cpan-maker]> section.


=head1 ENVIRONMENT

=over 4

=item C<CPAN_MAKER_CONFIG>

Path to the configuration file. Used when no file is passed to
C<new>. Allows the config file location to be set once in your shell
profile:

 export CPAN_MAKER_CONFIG=~/.cpan-makerrc

=back

C<CPAN_MAKER_CONFIG> takes precedence over the automatically
discovered files but can be overwritten by an explicit constructor
argument.

=head1 SEE ALSO

L<CPAN::Maker::Bootstrapper> - the scaffolding tool that uses this module

L<Config::Tiny> - the INI file parser underlying this module

=head1 AUTHOR

Rob Lauer - E<lt>rlauer@treasurersbriefcase.comE<gt>

=head1 LICENSE

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
