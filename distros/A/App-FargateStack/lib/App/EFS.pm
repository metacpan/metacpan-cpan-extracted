package App::EFS;

use strict;
use warnings;

use Amazon::API::EFS;

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

########################################################################
sub _api_class { return 'Amazon::API::EFS'; }
########################################################################

########################################################################
sub _legacy_empty_response_allowed {
########################################################################
  my ( $self, $operation ) = @_;

  return $operation eq 'DeleteFileSystem' || $operation eq 'DeleteMountTarget';
}

########################################################################
sub describe_file_systems {
########################################################################
  my ( $self, $file_system_id, $query ) = @_;

  return $self->_request( 'DescribeFileSystems', { $file_system_id ? ( FileSystemId => $file_system_id ) : () }, $query );
}

########################################################################
sub describe_mount_targets {
########################################################################
  my ( $self, $efs_id, $query ) = @_;

  return $self->_request( 'DescribeMountTargets', { FileSystemId => $efs_id }, $query );
}

########################################################################
sub describe_file_system_by_token {
########################################################################
  my ( $self, $token ) = @_;

  return $self->_request( 'DescribeFileSystems', { CreationToken => $token }, 'FileSystems' );
}

########################################################################
sub create_file_system {
########################################################################
  my ( $self, $parameters ) = @_;

  return $self->_request( 'CreateFileSystem', $parameters );
}

########################################################################
sub create_mount_target {
########################################################################
  my ( $self, $id, $subnet, $group ) = @_;

  return $self->_request(
    'CreateMountTarget',
    { FileSystemId   => $id,
      SubnetId       => $subnet,
      SecurityGroups => [$group],
    }
  );
}

########################################################################
sub describe_mount_target_security_groups {
########################################################################
  my ( $self, $id ) = @_;

  return $self->_request( 'DescribeMountTargetSecurityGroups', { MountTargetId => $id }, 'SecurityGroups' );
}

########################################################################
sub delete_mount_target {
########################################################################
  my ( $self, $id ) = @_;

  return $self->_request( 'DeleteMountTarget', { MountTargetId => $id } );
}

########################################################################
sub delete_file_system {
########################################################################
  my ( $self, $id ) = @_;

  return $self->_request( 'DeleteFileSystem', { FileSystemId => $id } );
}

1;
