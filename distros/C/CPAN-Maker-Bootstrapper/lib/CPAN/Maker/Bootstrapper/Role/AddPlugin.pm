package CPAN::Maker::Bootstrapper::Role::AddPlugin;

use strict;
use warnings;

use CLI::Simple ();
use CLI::Simple::Constants qw(:booleans);

use English qw(-no_match_vars);
use File::ShareDir qw(dist_dir);
use File::Copy;
use File::Path qw(make_path);
use Scalar::Util qw(reftype);
use YAML::Tiny;

use Role::Tiny;

our $VERSION = '2.6.7';

########################################################################
sub cmd_add_plugin {
########################################################################
  my ($self) = @_;

  my ($plugin) = $self->get_args;

  die "ERROR: usage: add-plugin plugin-name\n"
    if !$plugin;

  my $distribution_name = sprintf 'CPAN-Maker-Bootstrapper-Role-%s', $plugin;

  my $dist_dir = eval { return dist_dir($distribution_name); };

  die "ERROR: no such plugin $plugin\n"
    if !$dist_dir;

  my $plugin_dir = sprintf '.roles/%s', $distribution_name;

  die "ERROR: plugin already exists. use --force to overwrite plugin\n"
    if !$self->get_force && -d $plugin_dir;

  if ( !-d $plugin_dir ) {
    make_path($plugin_dir)
      or die "ERROR: could not create $plugin_dir\n";
  }

  die "ERROR: distribution does not contain a role.yml file\n"
    if !-e "$dist_dir/role.yml";

  foreach my $file (qw(role.yml role.mk)) {
    next if !-f "$plugin_dir/$file";

    rename "$plugin_dir/$file", "$plugin_dir/$file.bak"
      or die "ERROR: could not create backup file: $file\n";
  }

  eval {
    copy "$dist_dir/role.yml", "$plugin_dir/role.yml"
      or die "ERROR: could not copy role.yml to $plugin_dir/role.yml\n";

    if ( -f "$dist_dir/role.mk" ) {
      copy "$dist_dir/role.mk", "$plugin_dir/role.mk"
        or die "ERROR: could not copy role.mk to $plugin_dir/role.mk\n";
    }

    $self->_check_roles($plugin_dir);
  };

  my $err = $EVAL_ERROR;

  if ($err) {
    unlink "$plugin_dir/role.yml";
    unlink "$plugin_dir/role.mk";

    # if one or more of the .bak files do not exist this will fail silently - no harm, no foul
    rename "$plugin_dir/role.yml.bak", "$plugin_dir/role.yml";
    rename "$plugin_dir/role.mk.bak",  "$plugin_dir/role.mk";
    die "ERROR: could not install plugin\n$err";
  }

  unlink "$plugin_dir/role.yml.bak";
  unlink "$plugin_dir/role.mk.bak";
  print {*STDOUT} <<"END_OF_TEXT";
Plugin $plugin successfully installed.

Plugin commands are now available. Try 'cmb -h' or 'cmb COMMAND -h'.
Use 'make help' to see available Makefile targets.

To make this plugin available to others who check out the project,
consider adding its files to version control:

  git add .roles/$distribution_name/

END_OF_TEXT
  return $SUCCESS;
}

########################################################################
sub _check_roles {
########################################################################
  my ( $self, $plugin_dir ) = @_;

  my $manifest_file = "$plugin_dir/role.yml";
  my $roles         = eval {
    my $manifest = YAML::Tiny::LoadFile($manifest_file);
    return $manifest->{roles};
  };

  die "ERROR: unable to determine roles from role.yml\n"
    if !$roles || $EVAL_ERROR;

  die "ERROR: roles must be a mapping of command names to role declarations\n"
    if !ref $roles || reftype($roles) ne 'HASH';

  my $primary = $self->get_dist_dir . '/cpan-maker-bootstrapper.yml';
  my @plugins = grep { $_ ne $manifest_file } glob '.roles/*/role.yml';

  # Validate the same merged manifest that cmb will load on its next
  # invocation, without replacing the active application's manifest.
  local $CPAN::Maker::Bootstrapper::Role::AddPlugin::ManifestCheck::_CLI_MANIFEST;

  CLI::Simple->_load_manifest( __PACKAGE__ . '::ManifestCheck', $primary, @plugins, $manifest_file, );

  my $manifest = $CPAN::Maker::Bootstrapper::Role::AddPlugin::ManifestCheck::_CLI_MANIFEST;

  # Core option accessors are used by the common initialization role.
  # A plugin must not restrict their availability to its own commands.
  my $core = YAML::Tiny::LoadFile($primary);
  my ( undef, $core_options ) = CLI::Simple->normalize_option_specs( $core->{options} // [] );

  foreach my $name ( sort keys %{$core_options} ) {
    die sprintf "ERROR: core option '%s' must remain global\n", $name
      if $manifest->{_scoped}{$name};
  }

  # CLI::Simple has already resolved inherited and multiple roles.
  # Load only those contributed by the plugin being registered.
  my %classes;

  foreach my $command ( keys %{$roles} ) {
    foreach my $path ( keys %{ $manifest->{_roles} } ) {
      next if $path ne $command && index( $path, "$command " ) != 0;

      foreach my $class ( @{ $manifest->{_roles}{$path} } ) {
        $classes{$class} = 1;
      }
    }
  }

  foreach my $class ( sort keys %classes ) {
    eval {
      my $package_name = $class;
      $package_name =~ s{::}{/}xmsg;

      require "$package_name.pm";
      1;
    } or die "ERROR: $class cannot be loaded\n$EVAL_ERROR";
  }

  return;
}

1;
