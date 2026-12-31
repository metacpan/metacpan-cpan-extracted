package App::FargateStack::Builder::EFS;

use strict;
use warnings;

use Carp;
use Digest::SHA qw(sha256_hex);
use JSON;
use List::Util qw(any uniq);
use App::FargateStack::Constants;
use App::FargateStack::Ownership qw(owner_tag has_owner_tag resource_boolean retain_resource arn_in_scope);

use App::FargateStack::Builder::Utils qw(log_die);

use Role::Tiny;

########################################################################
sub add_volumes {
########################################################################
  my ( $self, $task ) = @_;

  return
    if !$task->{efs};

  require App::EFS;

  my $efs = $self->fetch_efs();

  my $efs_config = $task->{efs};

  my $filesystem = $efs_config->{id} ? $efs_config : $self->get_config->{efs} // {};
  my $id         = $filesystem->{id};
  my ( $path, $mount_point ) = @{$efs_config}{qw(path mount_point)};

  if ( !$mount_point ) {
    $self->log_error('task:efs WARNING: no mount point defined...using /mnt');
  }

  my $arn      = $filesystem->{arn};
  my $readonly = resource_boolean( $efs_config, 'readonly', $FALSE );

  log_die( $self, 'ERROR: no id set for EFS volume' )
    if !$id;

  # - validate id -
  if ( !$arn || !$self->get_cache ) {
    $self->log_info( 'task: validating EFS id: [%s]...', $id );

    my $file_system = $efs->describe_file_systems( $id, 'FileSystems' );

    $efs->check_result( message => 'ERROR: could not describe EFS file system [%s]', $id );

    log_die( $self, "ERROR: no such EFS file system (%s) found\n", $id )
      if !@{ $file_system // [] };

    log_die( $self, 'ERROR: no ARN returned for EFS file system [%s]', $id )
      if !$file_system->[0]->{FileSystemArn};

    $arn = $filesystem->{arn} = $file_system->[0]->{FileSystemArn};

    $self->log_info( 'task: EFS ARN: [%s]', $arn );
  }

  $self->log_info( 'task: EFS [%s] mount [%s] mode: [%s]', $id, $mount_point // '/mnt',
    $readonly ? 'read-only' : 'read-write' );

  return (
    [ { name                   => 'efs-volume',
        efsVolumeConfiguration => {
          fileSystemId      => $id,
          rootDirectory     => $path // q{/},
          transitEncryption => 'ENABLED'
        }
      }
    ],
    [ { sourceVolume  => 'efs-volume',
        containerPath => $mount_point // '/mnt',
        readOnly      => $readonly ? $JSON::true : $JSON::false,
      }
    ]
  );
}

########################################################################
sub efs_creation_token {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  croak 'ERROR: efs must be a mapping'
    if ref $config->{efs} ne 'HASH';

  my $name = $config->{efs}->{name};

  croak 'ERROR: efs.name must be a nonempty string'
    if !defined $name || ref $name || !length $name || length $name > 256;

  return sha256_hex( join qq{\0}, owner_tag($config), $name );
}

########################################################################
sub efs_group_name {
########################################################################
  my ($self) = @_;

  return sprintf 'afs-efs-%s', $self->efs_creation_token;
}

########################################################################
sub find_stack_efs {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  my $efs    = $self->fetch_efs;
  my $token  = $self->efs_creation_token;
  my $list   = $efs->describe_file_system_by_token($token);

  my $found = $efs->check_result(
    message => 'ERROR: could not discover filesystem [%s]',
    params  => [ $config->{efs}->{name} ],
    regexp  => qr/FileSystemNotFound/xsm,
  );

  $list = []
    if !$found;

  croak 'ERROR: invalid EFS discovery response'
    if ref $list ne 'ARRAY' || @{$list} > 1;

  my ($filesystem) = @{$list};

  if ( !$filesystem ) {
    my $id = $config->{efs}->{id};

    if ($id) {
      # A saved ID is metadata, not authority to adopt or delete an
      # unrelated filesystem when the creation token cannot be found.
      my $by_id  = $efs->describe_file_systems( $id, 'FileSystems' );
      my $exists = $efs->check_result(
        message => 'ERROR: could not check saved EFS ID [%s]',
        params  => [$id],
        regexp  => qr/FileSystemNotFound/xsm
      );

      croak 'ERROR: saved EFS ID does not match the stack creation token'
        if $exists && ( ref $by_id ne 'ARRAY' || @{$by_id} );
    }

    return;
  }

  croak 'ERROR: EFS identity or ownership not established'
    if !$filesystem->{FileSystemId}
    || ( $filesystem->{CreationToken} // q{} ) ne $token
    || ( $filesystem->{OwnerId} // q{} ) ne ( $config->{account} // q{} )
    || !$config->{account}
    || !$config->{region}
    || !arn_in_scope( $config, $filesystem->{FileSystemArn}, 'elasticfilesystem' )
    || $filesystem->{FileSystemArn} !~ m{/\Q$filesystem->{FileSystemId}\E\z}xsm
    || !has_owner_tag( $config, $filesystem->{Tags} )
    || ( $config->{efs}->{id} && $config->{efs}->{id} ne $filesystem->{FileSystemId} );

  return $filesystem;
}

########################################################################
sub find_efs_group {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  my $ec2    = $self->get_ec2;
  my $name   = $self->efs_group_name;
  my $group  = $ec2->describe_security_group($name);

  $ec2->check_result( message => 'ERROR: could not discover EFS security group [%s]', $name );

  return
    if !$group;

  croak 'ERROR: EFS security group ownership not established'
    if !$group->{GroupId}
    || ( $group->{VpcId} // q{} ) ne ( $config->{vpc_id} // q{} )
    || !$config->{vpc_id}
    || ( $group->{OwnerId} // q{} ) ne ( $config->{account} // q{} )
    || !has_owner_tag( $config, $group->{Tags} );

  return $group->{GroupId};
}

########################################################################
sub efs_mount_subnets {
########################################################################
  my ($self) = @_;

  my $config  = $self->get_config;
  my $subnets = $self->get_subnets;
  my $ec2     = $self->get_ec2;

  # Tasks can be placed in any configured private AZ. Ad hoc tasks can
  # explicitly select public subnets, so cover those AZs as well.
  my @ids = uniq @{ $subnets->{private} // [] }, @{ $subnets->{public} // [] };

  croak 'ERROR: EFS requires configured subnets'
    if !@ids;

  my $details = $ec2->describe_subnets( { subnets => \@ids, query => 'Subnets' } );

  $ec2->check_result( message => 'ERROR: could not describe EFS mount-target subnets' );

  croak 'ERROR: incomplete EFS subnet discovery'
    if ref $details ne 'ARRAY';

  my %details = map { $_->{SubnetId} => $_ } @{$details};
  my %zones;

  foreach my $id (@ids) {
    my $subnet = $details{$id};

    croak sprintf 'ERROR: invalid EFS subnet [%s]', $id
      if !$subnet || !$subnet->{AvailabilityZone} || ( $subnet->{VpcId} // q{} ) ne $config->{vpc_id};

    # The configured ordering prefers private subnets.
    $zones{ $subnet->{AvailabilityZone} } //= $id;
  }

  return \%zones;
}

########################################################################
sub stack_efs_targets {
########################################################################
  my ( $self, $id ) = @_;

  my $efs     = $self->fetch_efs;
  my $targets = $efs->describe_mount_targets( $id, 'MountTargets' );

  $efs->check_result( message => 'ERROR: could not describe mount targets for [%s]', $id );

  croak 'ERROR: invalid mount-target inventory'
    if ref $targets ne 'ARRAY';

  foreach my $target ( @{$targets} ) {
    croak 'ERROR: invalid EFS mount target'
      if !$target->{MountTargetId} || ( $target->{FileSystemId} // q{} ) ne $id;
  }

  return $targets;
}

########################################################################
sub efs_wait {
########################################################################
  my ( $self, $description, $ready ) = @_;

  foreach my $attempt ( 1 .. 120 ) {
    return $TRUE
      if $ready->();

    $self->log_info( 'efs: waiting for %s...', $description );
    sleep 5;
  }

  croak sprintf 'ERROR: timed out waiting for EFS %s', $description;
}

########################################################################
sub build_efs {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  my $spec   = $config->{efs};
  my $dryrun = $self->get_dryrun;

  my $token = $self->efs_creation_token;

  retain_resource( $spec, $TRUE );
  my $zones = $self->efs_mount_subnets;
  my $efs   = $self->fetch_efs;
  my $ec2   = $self->get_ec2;

  my $filesystem = $self->find_stack_efs;
  my $group      = $self->find_efs_group;

  if ($filesystem) {
    $self->inc_existing_resources( efs => $filesystem->{FileSystemId} );
  }
  else {
    $self->inc_required_resources( efs => $spec->{name} );
    $self->log_info( 'efs: filesystem [%s] will be created', $spec->{name} );

    # Do not use a stale ID or persist a speculative one.
    delete @{$spec}{qw(id arn)};

    if ( !$dryrun ) {
      $filesystem = $efs->create_file_system(
        { CreationToken   => $token,
          Encrypted       => JSON::true,
          PerformanceMode => 'generalPurpose',
          ThroughputMode  => 'bursting',
          Tags => [ { Key => 'Name', Value => $spec->{name} }, { Key => 'CreatedBy', Value => owner_tag($config) }, ],
        }
      );
      $efs->check_result( message => 'ERROR: could not create EFS filesystem [%s]', $spec->{name} );

      croak 'ERROR: no EFS filesystem ID returned'
        if !$filesystem || !$filesystem->{FileSystemId};

      $spec->{id} = $filesystem->{FileSystemId};
    }
  }

  if ($group) {
    $self->inc_existing_resources( security_groups => [$group] );
  }
  else {
    my $name = $self->efs_group_name;
    $self->inc_required_resources( security_groups => [$name] );
    $self->log_info( 'efs: security group [%s] will be created', $name );

    if ( !$dryrun ) {
      $group
        = $ec2->create_security_group( $name, 'EFS mount targets', [ { Key => 'CreatedBy', Value => owner_tag($config) } ] );
      $ec2->check_result( message => 'ERROR: could not create EFS security group [%s]', $name );

      croak 'ERROR: no EFS security group ID returned'
        if !$group;
    }
  }

  my $id = $filesystem ? $filesystem->{FileSystemId} : undef;

  if ($id) {
    $spec->{id} = $id;

    if ( !$dryrun ) {
      $self->efs_wait(
        "filesystem $id",
        sub {
          $filesystem = $self->find_stack_efs;

          croak 'ERROR: EFS filesystem is being deleted or is in an error state'
            if $filesystem && ( $filesystem->{LifeCycleState} // q{} ) =~ /\A(?:deleting|deleted|error)\z/xsm;

          return $filesystem && ( $filesystem->{LifeCycleState} // q{} ) eq 'available';
        }
      );
    }

    $spec->{arn} = $filesystem->{FileSystemArn}
      if $filesystem->{FileSystemArn};
  }

  my $targets = $id ? $self->stack_efs_targets($id) : [];
  my %targets;

  foreach my $target ( @{$targets} ) {
    croak 'ERROR: EFS mount target is outside the configured VPC'
      if ( $target->{VpcId} // q{} ) ne $config->{vpc_id} || !$target->{AvailabilityZoneName};

    $targets{ $target->{AvailabilityZoneName} } = $target;
  }

  foreach my $zone ( sort keys %{$zones} ) {
    my $target = $targets{$zone};

    if ($target) {
      my $target_id = $target->{MountTargetId};

      croak sprintf 'ERROR: EFS mount target [%s] is being deleted or is in an error state', $target_id
        if ( $target->{LifeCycleState} // q{} ) =~ /\A(?:deleting|deleted|error)\z/xsm;

      if ( ( $target->{LifeCycleState} // q{} ) ne 'available' ) {
        if ($dryrun) {
          $self->log_info( 'efs: mount target [%s] must become available before validation', $target_id );
          $self->inc_existing_resources( efs_mount_targets => [$target_id] );
          next;
        }

        $self->efs_wait(
          "mount target $target_id",
          sub {
            return
              any { $_->{MountTargetId} eq $target_id && ( $_->{LifeCycleState} // q{} ) eq 'available' }
              @{ $self->stack_efs_targets($id) };
          }
        );
      }

      my $groups = $efs->describe_mount_target_security_groups($target_id);
      $efs->check_result( message => 'ERROR: could not describe mount target security groups [%s]', $target_id );

      croak sprintf 'ERROR: mount target [%s] does not use the stack EFS security group', $target_id
        if !$group || ref $groups ne 'ARRAY' || !any { $_ eq $group } @{$groups};

      $self->inc_existing_resources( efs_mount_targets => [$target_id] );
      next;
    }

    $self->inc_required_resources( efs_mount_targets => [ $zones->{$zone} ] );
    $self->log_info( 'efs: mount target in [%s] will be created', $zones->{$zone} );

    if ( !$dryrun ) {
      $efs->create_mount_target( $id, $zones->{$zone}, $group );
      $efs->check_result( message => 'ERROR: could not create mount target in [%s]', $zones->{$zone} );
    }
  }

  if ( !$dryrun ) {
    $self->efs_wait(
      "mount targets for $id",
      sub {
        my $current   = $self->stack_efs_targets($id);
        my %available = map { $_->{AvailabilityZoneName} => 1 }
          grep { ( $_->{LifeCycleState} // q{} ) eq 'available' } @{$current};

        return !any { !$available{$_} } keys %{$zones};
      }
    );
  }

  return;
}

1;
