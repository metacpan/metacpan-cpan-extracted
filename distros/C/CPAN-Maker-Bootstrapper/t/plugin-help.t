#!/usr/bin/env perl

use strict;
use warnings;

use CLI::Simple ();
use CPAN::Maker::Bootstrapper::Role::AddPlugin;
use Cwd qw(abs_path getcwd);
use English qw(-no_match_vars);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Role::Tiny;
use Test::More;

{
  package Local::Plugin::Installer;

  use Role::Tiny::With;

  with 'CPAN::Maker::Bootstrapper::Role::AddPlugin';

  sub get_dist_dir {
    my ($self) = @_;

    return $self->{dist_dir};
  }

  sub get_args {
    return 'Example';
  }

  sub get_force {
    return 1;
  }
}

########################################################################
sub write_file {
########################################################################
  my ( $file, $content ) = @_;

  open my $fh, '>', $file
    or die "$file: $ERRNO";

  print {$fh} $content;
  close $fh
    or die "$file: $ERRNO";

  return;
}

########################################################################
sub read_file {
########################################################################
  my ($file) = @_;

  open my $fh, '<', $file
    or die "$file: $ERRNO";

  local $INPUT_RECORD_SEPARATOR;
  my $content = <$fh>;
  close $fh;

  return $content;
}

########################################################################
sub capture_help {
########################################################################
  my ( $primary, @args ) = @_;

  my $code = <<'CODE';
use CLI::Simple ();
package Local::Plugin::CLI;
use parent qw(CLI::Simple);
my $primary = shift @ARGV;
CLI::Simple->_load_manifest(__PACKAGE__, $primary, glob '.roles/*/role.yml');
exit __PACKAGE__->main;
CODE

  # Help exits from CLI::Simple. Use a separate process to test that
  # behavior without adding a test dependency.
  local $ENV{MODULINO_WRAPPER} = 'cmb';

  open my $fh, '-|', $EXECUTABLE_NAME, ( map { "-I$_" } grep { !ref $_ } @INC ), '-e', $code, '--', $primary, @args
    or die $OS_ERROR;

  my $output = join q{}, <$fh>;
  my $ok = close $fh;

  ok $ok, 'help exits successfully';

  return $output;
}

my ($primary) = map { abs_path($_) } grep { -f $_ } qw(cpan-maker-bootstrapper.yml share/cpan-maker-bootstrapper.yml);

BAIL_OUT('Cannot locate cpan-maker-bootstrapper.yml')
  if !$primary;

my $cwd = getcwd();
local @INC = map { ref $_ ? $_ : File::Spec->rel2abs($_) } @INC;
my $dir = tempdir( CLEANUP => 1 );

chdir $dir
  or die $OS_ERROR;

my $plugin_dir = '.roles/CPAN-Maker-Bootstrapper-Role-Example';
my $other_dir  = '.roles/CPAN-Maker-Bootstrapper-Role-Other';
my $dist_dir   = "$dir/dist";
my $manifest   = "$plugin_dir/role.yml";

make_path( $plugin_dir, $other_dir, $dist_dir, 'lib/Local/Plugin' );

copy( $primary, "$dist_dir/cpan-maker-bootstrapper.yml" )
  or die $OS_ERROR;

local @INC = ( "$dir/lib", @INC );

foreach my $role (qw(List Create Audit)) {
  write_file( "lib/Local/Plugin/$role.pm", <<"MODULE" );
package Local::Plugin::$role;
use Role::Tiny;
1;
MODULE
}

# This extension must not be loaded when validating another plugin.
write_file( "$other_dir/role.yml", <<'YAML' );
roles:
  unrelated: Local::Plugin::Unavailable
YAML

my $installer = bless { dist_dir => $dist_dir }, 'Local::Plugin::Installer';

my $extended = <<'YAML';
roles:
  example-list: Local::Plugin::List
  example-create:
    role:
      - Local::Plugin::Create
      - Local::Plugin::Audit
    description: Create an example
    options:
      - example-name
    required:
      - example-name
  example:
    role: Local::Plugin::List
    description: Manage examples
    commands:
      list:
        description: List examples
      audit:
        role: Local::Plugin::Audit
        description: Audit examples
options:
  - spec: example-name=s
    description: Example name
YAML

########################################################################
subtest 'plugin registration' => sub {
########################################################################
  write_file( $manifest, "roles:\n  example-list: Local::Plugin::List\n" );
  ok eval { $installer->_check_roles($plugin_dir); 1 }, 'legacy scalar role accepted';

  write_file( $manifest, $extended );
  ok eval { $installer->_check_roles($plugin_dir); 1 }, 'metadata, role arrays and nested commands accepted'
    or diag $EVAL_ERROR;

  ok exists $INC{'Local/Plugin/List.pm'}, 'scalar and inherited role loaded';
  ok exists $INC{'Local/Plugin/Create.pm'}, 'first additional role loaded';
  ok exists $INC{'Local/Plugin/Audit.pm'}, 'second additional role loaded';
  ok !exists $INC{'Local/Plugin/Unavailable.pm'}, 'other plugin role not loaded';

  return;
};

########################################################################
subtest 'invalid declarations' => sub {
########################################################################
  my @cases = (
    [ "roles:\n  example-list: Local::Plugin::Missing\n", qr/Local::Plugin::Missing\ cannot\ be\ loaded/xsm, 'missing module' ],
    [ "roles:\n  install: Local::Plugin::List\n", qr/duplicate\ command/xsm, 'core command collision' ],
    [ "roles:\n  example:\n    role: Local::Plugin::List\n    options:\n      - nonexistent\n",
      qr/unknown\ option/xsm, 'unknown option reference' ],
    [ "roles:\n  example:\n    role: Local::Plugin::List\n    options:\n      - force\n",
      qr/core\ option\ 'force'\ must\ remain\ global/xsm, 'core option cannot be scoped' ],
    [ "roles:\n  example:\n    description: No role\n", qr/missing\ role/xsm, 'missing role' ],
  );

  foreach my $case (@cases) {
    my ( $yaml, $error, $description ) = @{$case};

    write_file( $manifest, $yaml );
    eval { $installer->_check_roles($plugin_dir); };

    like $EVAL_ERROR, $error, $description;
  }

  return;
};

########################################################################
subtest 'failed replacement' => sub {
########################################################################
  write_file( $manifest, $extended );
  write_file( "$plugin_dir/role.mk", "# original makefile\n" );

  my $replacement = "$dir/replacement";
  make_path($replacement);
  write_file( "$replacement/role.yml", "roles:\n  example: Local::Plugin::Missing\n" );
  write_file( "$replacement/role.mk", "# replacement makefile\n" );

  {
    no warnings 'redefine';

    local *CPAN::Maker::Bootstrapper::Role::AddPlugin::dist_dir = sub { return $replacement; };

    eval { $installer->cmd_add_plugin; };
    like $EVAL_ERROR, qr/could\ not\ install\ plugin/xsm, 'invalid replacement rejected';
  }

  is read_file($manifest), $extended, 'prior manifest restored';
  is read_file("$plugin_dir/role.mk"), "# original makefile\n", 'prior makefile restored';

  return;
};

########################################################################
subtest 'plugin help' => sub {
########################################################################
  write_file( $manifest, $extended );

  my $application = "$dist_dir/cpan-maker-bootstrapper.yml";

  my $output = capture_help( $application, '-h' );
  like $output, qr/Create\ an\ example/xsm, 'plugin description shown in root help';
  like $output, qr/Manage\ examples/xsm, 'group description shown';
  unlike $output, qr/--example-name/xsm, 'scoped option omitted at root';
  like $output, qr/--force/xsm, 'core option remains global';

  $output = capture_help( $application, 'example-create', '-h' );
  like $output, qr/Example\ name.*required/xsm, 'option description and requirement shown';
  like $output, qr/--force/xsm, 'core option shown in command help';

  $output = capture_help( $application, 'example', '-h' );
  like $output, qr/Audit\ examples/xsm, 'nested command description shown';

  return;
};

chdir $cwd
  or die $OS_ERROR;

done_testing;

1;
