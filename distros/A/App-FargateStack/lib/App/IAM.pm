package App::IAM;

use strict;
use warnings;

use Amazon::API::IAM;
use Carp;
use JSON;
use Scalar::Util qw(reftype);
use URI::Escape qw(uri_unescape);

use parent qw(App::Command);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(policy_document policy_name role_name unlink));

########################################################################
sub _api_class { return 'Amazon::API::IAM'; }
########################################################################

########################################################################
sub _decode_document {
########################################################################
  my ( $self, $document ) = @_;

  return $document
    if ref $document && reftype($document) eq 'HASH';

  croak 'Invalid IAM policy document'
    if !defined $document || ref $document;

  # IAM query responses contain URL-encoded JSON; do not unescape
  # an already-decoded JSON string containing literal percent escapes.
  $document = uri_unescape($document)
    if $document !~ /\A\s*\{/xsm;

  my $policy = decode_json($document);

  croak 'Invalid IAM policy document'
    if !ref $policy || reftype($policy) ne 'HASH';

  return $policy;
}

########################################################################
sub _validate_response {
########################################################################
  my ( $self, $operation, $response ) = @_;

  if ( $operation eq 'GetRolePolicy' ) {
    $response->{PolicyDocument} = $self->_decode_document( $response->{PolicyDocument} );
  }
  elsif ( $operation eq 'GetRole' || $operation eq 'CreateRole' ) {
    my $role = $response->{Role};

    croak sprintf 'IAM %s response missing role ARN', $operation
      if !ref $role || reftype($role) ne 'HASH' || !$role->{Arn};

    if ( exists $role->{AssumeRolePolicyDocument} ) {
      $role->{AssumeRolePolicyDocument} = $self->_decode_document( $role->{AssumeRolePolicyDocument} );
    }
  }
  elsif ( $operation eq 'CreatePolicy' ) {
    my $policy = $response->{Policy};

    croak 'IAM CreatePolicy response missing policy ARN'
      if !ref $policy || reftype($policy) ne 'HASH' || !$policy->{Arn};
  }

  return;
}

########################################################################
sub policy_exists {
########################################################################
  my ($self) = @_;

  my $name = $self->get_policy_name;

  my $policies = $self->_request( 'ListPolicies', { Scope => 'Local' }, 'Policies' );

  return
    if $self->get_error;

  my ($policy) = grep { $_->{PolicyName} eq $name } @{ $policies // [] };
  my $arn = $policy ? $policy->{Arn} : undef;

  $self->set_last_result( JSON->new->allow_nonref->utf8->encode($arn) );

  return $arn;
}

########################################################################
sub delete_role_policy {
########################################################################
  my ( $self, $role_name, $policy_name ) = @_;

  return $self->_request( 'DeleteRolePolicy', { RoleName => $role_name, PolicyName => $policy_name } );
}

########################################################################
sub delete_role {
########################################################################
  my ( $self, $role_name ) = @_;

  return $self->_request( 'DeleteRole', { RoleName => $role_name } );
}

########################################################################
sub create_policy {
########################################################################
  my ($self) = @_;

  my $arn = $self->policy_exists;

  $self->check_result( message => 'ERROR: could not inspect policy [%s]', $self->get_policy_name );

  return $arn
    if $arn;

  my $policy = $self->_request( 'CreatePolicy',
    { PolicyName => $self->get_policy_name, PolicyDocument => encode_json( $self->get_policy_document ) }, 'Policy' );

  return
    if !$policy;

  $arn = $policy->{Arn};
  $self->set_last_result( JSON->new->allow_nonref->utf8->encode($arn) );

  return $arn;
}

########################################################################
sub is_policy_attached {
########################################################################
  my ( $self, $role_name, $policy_arn ) = @_;

  my $policies = $self->_request( 'ListAttachedRolePolicies', { RoleName => $role_name }, 'AttachedPolicies' );

  return
    if $self->get_error;

  my ($policy) = grep { $_->{PolicyArn} eq $policy_arn } @{ $policies // [] };
  my $arn = $policy ? $policy->{PolicyArn} : undef;

  $self->set_last_result( JSON->new->allow_nonref->utf8->encode($arn) );

  return $arn;
}

########################################################################
sub role_exists {
########################################################################
  my ( $self, $role_name, $query ) = @_;

  $role_name //= $self->get_role_name;

  return $self->_request( 'GetRole', { RoleName => $role_name }, $query );
}

########################################################################
sub get_role_policy {
########################################################################
  my ( $self, $role_name, $policy_name ) = @_;

  return $self->_request( 'GetRolePolicy', { RoleName => $role_name, PolicyName => $policy_name }, 'PolicyDocument' );
}

########################################################################
sub put_role_policy {
########################################################################
  my ( $self, %args ) = @_;

  my ( $role_name, $policy_name, $policy ) = @args{qw(role_name policy_name policy)};

  $role_name //= $self->get_role_name;

  return $self->_request( 'PutRolePolicy',
    { RoleName => $role_name, PolicyName => $policy_name, PolicyDocument => encode_json($policy) } );
}

########################################################################
sub create_role {
########################################################################
  my ( $self, $role_name, $trust_policy ) = @_;

  $role_name //= $self->get_role_name;

  my $role = $self->role_exists( $role_name, 'Role' );

  $self->check_result(
    message => 'ERROR: could not inspect role [%s]',
    params  => [$role_name],
    regexp  => qr/\bNoSuchEntity\b/xsmi
  );

  if ( !$role ) {
    $role = $self->_request( 'CreateRole', { RoleName => $role_name, AssumeRolePolicyDocument => encode_json($trust_policy) },
      'Role' );
  }

  return
    if !$role;

  my $arn = $role->{Arn};
  $self->set_last_result( JSON->new->allow_nonref->utf8->encode($arn) );

  return $arn;
}

########################################################################
sub simulate_passrole {
########################################################################
  my ( $self, $policy_source_arn, $resource_arns, $passed_to_service ) = @_;

  my $results = $self->_request(
    'SimulatePrincipalPolicy',
    { PolicySourceArn => $policy_source_arn,
      ActionNames     => ['iam:PassRole'],
      ResourceArns    => $resource_arns,
      ContextEntries  => [
        { ContextKeyName   => 'iam:PassedToService',
          ContextKeyValues => [$passed_to_service],
          ContextKeyType   => 'string',
        }
      ],
    },
    'EvaluationResults'
  );

  return
    if !defined $results;

  my @decisions = map { $_->{EvalDecision} } @{$results};

  $self->set_last_result( JSON->new->utf8->encode( \@decisions ) );

  return \@decisions;
}

1;
