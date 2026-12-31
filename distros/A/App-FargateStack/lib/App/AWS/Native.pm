package App::AWS::Native;

use strict;
use warnings;

use Amazon::Credentials;
use Carp;
use English qw(-no_match_vars);
use JSON;
use Scalar::Util qw(reftype);

use Role::Tiny;

use parent qw(Class::Accessor::Fast);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(profile region api api_context credentials_prefix));

requires qw(
  _api_class
  profile
  region
  get_no_profile
  get_log_level
  set_last_command
  set_last_result
  set_error
  set_error_code
);

########################################################################
sub _api_service {
########################################################################
  my ($self) = @_;

  my $class = $self->_api_class;
  $class =~ s/\AAmazon::API:://xsm;

  return $class;
}

########################################################################
# Credentials that are not in the standard variables are read from those
# that start with credentials_prefix, for example AWS_ROUTE53_.
########################################################################
sub _environment_credentials {
########################################################################
  my ($prefix) = @_;

  return (
    aws_access_key_id     => $ENV{"${prefix}ACCESS_KEY_ID"},
    aws_secret_access_key => $ENV{"${prefix}SECRET_ACCESS_KEY"},
    token                 => $ENV{"${prefix}SESSION_TOKEN"} || undef,
  );
}

########################################################################
sub _api {
########################################################################
  my ( $self, $paginate ) = @_;

  $paginate //= 1;

  my $region    = $self->region;
  my $profile   = $self->get_no_profile ? undef : $self->profile;
  my $prefix    = $self->get_credentials_prefix // q{};
  my $log_level = $self->get_log_level          // 'info';

  # Reuse the client only while its credential selection remains unchanged.
  my $context = join qq{\0}, $region, $profile // q{}, $ENV{AWS_PROFILE} // q{}, $prefix, $log_level, $paginate;

  my $api = $self->get_api;

  return $api
    if $api && $context eq ( $self->get_api_context // q{} );

  my %options = ( region => $region );

  if ($prefix) {
    %options = ( %options, _environment_credentials($prefix) );
  }
  elsif ( defined $profile ) {
    $options{profile} = $profile;
  }

  my $credentials = Amazon::Credentials->new(%options);

  my $class = $self->_api_class;

  $api = $class->new(
    credentials   => $credentials,
    region        => $region,
    log_level     => $log_level,
    raise_error   => 1,
    print_error   => 0,
    use_paginator => $paginate,
  );

  $self->set_api($api);
  $self->set_api_context($context);

  return $api;
}

########################################################################
sub _validate_query {
########################################################################
  my ( $self, $query ) = @_;

  croak sprintf 'Unsupported %s query: [%s]', $self->_api_service, $query
    if defined $query && length $query && $query !~ /\A[[:alpha:]_][[:alnum:]_]*\z/xsm;

  return;
}

########################################################################
sub _empty_response_allowed {
########################################################################
  my ( $self, $api, $operation ) = @_;

  my $operations = $api->can('get_botocore_operations') ? $api->get_botocore_operations // {} : {};
  my $action     = $operations->{$operation};

  if ( !$action ) {
    return $self->can('_legacy_empty_response_allowed') && $self->_legacy_empty_response_allowed($operation);
  }

  return 1
    if !$action->{output};

  my $shape = $api->get_botocore_shapes->{ $action->{output}->{shape} };

  return $shape && $shape->{type} eq 'structure' && !keys %{ $shape->{members} // {} };
}

########################################################################
sub _request {
########################################################################
  my ( $self, $operation, $parameters, $query, $paginate ) = @_;

  # Preserve App::AWS::check_result() without invoking the AWS CLI.
  $self->set_last_command( [$operation] );
  $self->set_last_result(q{});
  $self->set_error(q{});
  $self->set_error_code(0);

  my $service = $self->_api_service;
  my $result;

  my $ok = eval {
    $self->_validate_query($query);

    my $api      = $self->_api($paginate);
    my $response = defined $parameters ? $api->$operation($parameters) : $api->$operation();

    # A successful operation with no modeled output may return undef.
    if ( !ref $response && !length( $response // q{} ) && $self->_empty_response_allowed( $api, $operation ) ) {
      $response = {};
    }

    croak sprintf 'Invalid %s response for %s', $service, $operation
      if !ref $response || reftype($response) ne 'HASH';

    # Some services need to validate an otherwise successful response.
    $self->_validate_response( $operation, $response )
      if $self->can('_validate_response');

    $result = defined $query && length $query ? $response->{$query} : $response;

    $self->set_last_result( JSON->new->allow_nonref->utf8->encode($result) );

    return 1;
  };

  if ( !$ok ) {
    $self->set_error( $EVAL_ERROR ? "$EVAL_ERROR" : sprintf '%s %s failed', $service, $operation );
    $self->set_error_code(1);
    return;
  }

  return $result;
}

1;

__END__

=pod

=head1 NAME

App::AWS::Native - common native Amazon::API adapter support

=head1 SYNOPSIS

  use Amazon::API::ECR;
  use parent qw(App::Command);
  use Role::Tiny::With;

  with 'App::AWS';
  with 'App::AWS::Native';

  sub _api_class { return 'Amazon::API::ECR'; }

  sub describe_images {
    my ( $self, $repository_name ) = @_;

    return $self->_request('DescribeImages', { repositoryName => $repository_name }, 'imageDetails');
  }

=head1 DESCRIPTION

Compose this role alongside App::AWS in a native adapter. The adapter
loads its own Amazon::API service class and supplies C<_api_class()>.
The role reuses a client for the current credential, region and logging
context and records the result or error for C<check_result()>.

C<_request()> accepts an operation, a request hash (or undef for a
parameterless operation), and an optional top-level response member.
It does not interpret JMESPath expressions. An optional fourth argument
controls automatic pagination (enabled by default).

An adapter may override C<_validate_query()> to constrain the accepted
response members, or implement C<_validate_response($operation,
$response)> to reject service-specific unsuccessful responses. Both
validators signal failure by throwing an exception.

=cut
