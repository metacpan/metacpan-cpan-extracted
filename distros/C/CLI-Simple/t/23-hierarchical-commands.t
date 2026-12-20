#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use File::Temp qw(tempfile);
use Test::Exit;
use Test::More;
use CLI::Simple;

{
  package Local::Hierarchy::App;

  use parent qw(CLI::Simple);
}

{
  package Local::Hierarchy::Group;

  use Role::Tiny;

  sub cmd_commenter_list {
    my ($self) = @_;

    return [ $self->command, $self->get_site_id, $self->get_args ];
  }

  sub cmd_commenter_ban {
    my ($self) = @_;

    return [
      $self->command,
      $self->get_profile,
      $self->get_site_id,
      $self->get_commenter_id,
      $self->get_args,
    ];
  }
}

{
  package Local::Hierarchy::Audit;

  use Role::Tiny;

  sub cmd_commenter_audit_recent {
    my ($self) = @_;

    return [ $self->command, $self->get_site_id ];
  }
}

########################################################################
sub capture_help {
########################################################################
  my (@args) = @_;

  local @ARGV = @args;

  my $output = q{};

  open my $stdout, '>', \$output
    or die $OS_ERROR;

  {
    local *STDOUT = $stdout;

    exits_ok {
      Local::Hierarchy::App->main;
    }
    'help exits';
  }

  close $stdout
    or die $OS_ERROR;

  return $output;
}

my ( $fh, $file ) = tempfile( UNLINK => 1 );

print {$fh} <<'YAML';
---
abbreviations: 1
options:
  - help|h
  - profile=s
  - site-id=i
  - commenter-id=i
  - reason=s
roles:
  commenter:
    role: Local::Hierarchy::Group
    description: Manage commenters
    options:
      - site-id
    required:
      - site-id
    commands:
      list:
        description: List commenters
      ban:
        description: Ban a commenter
        options:
          - commenter-id
          - reason
        required:
          - commenter-id
      audit:
        role: Local::Hierarchy::Audit
        commands:
          recent:
            description: Recent activity
  other: Local::Hierarchy::Unloaded
alias:
  commands:
    com: commenter
    remove: commenter ban
YAML

close $fh
  or die $OS_ERROR;

CLI::Simple->_load_manifest( 'Local::Hierarchy::App', $file );

########################################################################
subtest 'normalized metadata' => sub {
########################################################################
  my $manifest = Local::Hierarchy::App->_manifest;

  is_deeply(
    $manifest->{_roles}{'commenter audit recent'},
    [qw(Local::Hierarchy::Group Local::Hierarchy::Audit)],
    'roles inherited along complete path',
  );

  is_deeply(
    $manifest->{_metadata}{'commenter ban'}{required},
    [qw(site_id commenter_id)],
    'requirements inherited',
  );

  return;
};

########################################################################
subtest 'contextual help' => sub {
########################################################################
  my $output = capture_help('-h');

  like( $output, qr/Manage\ commenters/xsm, 'root command shown' );
  unlike( $output, qr/List\ commenters/xsm, 'subcommand not shown at root' );
  unlike( $output, qr/--site-id/xsm, 'parent option omitted from root' );

  foreach my $args ( [qw(commenter)], [qw(commenter -h)] ) {
    $output = capture_help( @{$args} );

    like( $output, qr/List\ commenters/xsm, 'group lists children' );
    like( $output, qr/--site-id/xsm, 'group option shown' );
    unlike( $output, qr/--commenter-id/xsm, 'leaf option omitted' );
  }

  foreach my $args ( [qw(commenter ban -h)], [qw(help com ban)], [qw(remove -h)] ) {
    $output = capture_help( @{$args} );

    like( $output, qr/Ban\ a\ commenter/xsm, 'leaf description shown' );
    like( $output, qr/--site-id.*required/xsm, 'inherited requirement shown' );
    like( $output, qr/--commenter-id.*required/xsm, 'leaf requirement shown' );
    unlike( $output, qr/List\ commenters/xsm, 'sibling not shown' );
  }

  ok( !Local::Hierarchy::App->can('cmd_commenter_ban'), 'help does not compose role' );
  ok( !Local::Hierarchy::App->can('cmd_commenter_audit_recent'), 'help does not compose nested role' );

  return;
};

########################################################################
subtest 'dispatch with interspersed options and arguments' => sub {
########################################################################
  {
    local @ARGV = qw(--profile sandbox commenter --site-id 7 ban --commenter-id 5 first second);

    is_deeply(
      Local::Hierarchy::App->main,
      ['commenter ban', 'sandbox', 7, 5, qw(first second)],
      'leaf handler receives the path, inherited options and remaining arguments',
    );
  }

  ok( !Local::Hierarchy::App->can('cmd_commenter_audit_recent'), 'unselected role not composed' );

  {
    local @ARGV = qw(com li --site-id 9 ban);

    is_deeply(
      Local::Hierarchy::App->main,
      ['commenter list', 9, 'ban'],
      'alias and abbreviation resolve; leaf positional argument remains intact',
    );
  }

  {
    local @ARGV = qw(remove --site-id 2 --commenter-id 3);

    is_deeply(
      Local::Hierarchy::App->main,
      ['commenter ban', undef, 2, 3],
      'alias may target an entire path',
    );
  }

  {
    local @ARGV = qw(commenter audit recent --site-id 7);

    is_deeply(
      Local::Hierarchy::App->main,
      ['commenter audit recent', 7],
      'three levels dispatch to a role added by a child',
    );
  }

  return;
};

########################################################################
subtest 'invalid paths and options' => sub {
########################################################################
  {
    local @ARGV = qw(commenter absent --site-id 7);
    local $EVAL_ERROR;

    eval { Local::Hierarchy::App->main };

    like( $EVAL_ERROR, qr/Unknown\ command:\ commenter\ absent/xsm, 'unknown child rejected' );
  }

  {
    local @ARGV = qw(commenter ban --commenter-id 5);
    local $EVAL_ERROR;

    eval { Local::Hierarchy::App->main };

    like( $EVAL_ERROR, qr/Required\ option\ 'site_id'/xsm, 'missing inherited requirement rejected' );
  }

  {
    local @ARGV = qw(commenter list --site-id 7 --commenter-id 5);

    exits_ok {
      Local::Hierarchy::App->main;
    }
    'sibling option rejected before dispatch';
  }

  return;
};

done_testing;

1;
