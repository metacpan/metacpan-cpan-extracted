package App::WafV2;

use strict;
use warnings;

use Amazon::API::WAFV2;
use Carp;
use English qw(-no_match_vars);
use JSON;
use Scalar::Util qw(reftype);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

use parent qw(App::Command);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(scope));

########################################################################
sub _api_class { return 'Amazon::API::WAFV2'; }
########################################################################

########################################################################
sub _list {
########################################################################
  my ( $self, $operation, $key, $scope, $query ) = @_;

  $self->_validate_query($query);

  my $result = $self->_request( $operation, { Scope => $scope } );

  return
    if !$result;

  # Prefer Amazon::API pagination. Follow a remaining marker only if the
  # installed service metadata did not already aggregate all the pages.
  my @items = @{ $result->{$key} // [] };
  my %seen;
  my $marker = $result->{NextMarker};

  while ( defined $marker && length $marker ) {
    croak sprintf 'ERROR: repeated WAF pagination marker for %s', $operation
      if $seen{$marker}++;

    my $page = $self->_request( $operation, { Scope => $scope, NextMarker => $marker }, undef, 0 );

    return
      if !$page;

    push @items, @{ $page->{$key} // [] };
    $marker = $page->{NextMarker};
  }

  my $response = { %{$result}, $key => \@items };
  delete $response->{NextMarker};

  my $value = defined $query && length $query ? $response->{$query} : $response;

  $self->set_last_result( JSON->new->allow_nonref->utf8->encode($value) );

  return $value;
}

########################################################################
sub list_web_acls {
########################################################################
  my ( $self, %args ) = @_;

  my ( $scope, $query ) = @args{qw(scope query)};

  $scope //= $self->get_scope // 'REGIONAL';

  return $self->_list( 'ListWebACLs', 'WebACLs', $scope, $query );
}

########################################################################
sub list_regex_pattern_sets {
########################################################################
  my ( $self, %args ) = @_;

  my ( $scope, $name, $query ) = @args{qw(scope name query)};

  $scope //= $self->get_scope // 'REGIONAL';
  $query = 'RegexPatternSets'
    if $name || !defined $query;

  my $pattern_sets = $self->_list( 'ListRegexPatternSets', 'RegexPatternSets', $scope, $query );

  return
    if !defined $pattern_sets;

  return $pattern_sets
    if !$name;

  return [ grep { index( $_->{Name}, $name ) >= 0 } @{$pattern_sets} ];
}

########################################################################
sub get_regex_pattern_set {
########################################################################
  my ( $self, %args ) = @_;

  my ( $scope, $name, $id, $query ) = @args{qw(scope name id query)};

  $scope //= $self->get_scope // 'REGIONAL';

  return $self->_request( 'GetRegexPatternSet', { Name => $name, Id => $id, Scope => $scope }, $query );
}

########################################################################
sub update_regex_pattern_set {
########################################################################
  my ( $self, %args ) = @_;

  my ( $name, $id, $query, $patterns, $description, $scope ) = @args{qw(name id query patterns description scope)};

  $scope //= $self->get_scope // 'REGIONAL';

  croak 'usage: update_regex_pattern_set(name => name, scope => scope, id => id, patterns => patterns)'
    if !( $name && $scope && $id && $patterns );

  croak 'ERROR: patterns must be an array'
    if !ref $patterns || reftype($patterns) ne 'ARRAY';

  my $pattern_set = $self->get_regex_pattern_set( name => $name, scope => $scope, id => $id );
  $self->check_result( message => 'ERROR: Could not retrieve regex pattern set for: [%s]', $name );

  my @current_list = @{ $pattern_set->{RegexPatternSet}->{RegularExpressionList} };
  push @current_list, map { { RegexString => $_ } } @{$patterns};

  return $self->_request(
    'UpdateRegexPatternSet',
    { Name                  => $name,
      Id                    => $id,
      Scope                 => $scope,
      LockToken             => $pattern_set->{LockToken},
      RegularExpressionList => \@current_list,
      $description ? ( Description => $description ) : (),
    },
    $query,
  );
}

########################################################################
sub check_rules {
########################################################################
  my ($rules) = @_;

  if ( !ref $rules ) {
    croak sprintf 'ERROR: no such rules file [%s]', $rules // q{}
      if !defined $rules || !-s $rules;

    open my $fh, '<:raw', $rules
      or croak sprintf 'ERROR: could not read rules file [%s]: %s', $rules, $OS_ERROR;

    local $INPUT_RECORD_SEPARATOR;
    my $json = <$fh>;
    close $fh;

    $rules = decode_json($json);
  }

  croak 'ERROR: rules must be an array'
    if !ref $rules || reftype($rules) ne 'ARRAY';

  return $rules;
}

########################################################################
sub _default_action {
########################################################################
  my ($action) = @_;

  return { Allow => {} }
    if !defined $action;

  # Preserve the empty-action shorthand accepted by the old CLI adapter.
  return { $1 => {} }
    if !ref $action && $action =~ /\A(Allow|Block)=\{\}\z/xsm;

  $action = decode_json($action)
    if !ref $action;

  croak 'ERROR: default_action must be a hash'
    if !ref $action || reftype($action) ne 'HASH';

  return $action;
}

########################################################################
sub _visibility_config {
########################################################################
  my ( $config, $metric_name ) = @_;

  return {
    SampledRequestsEnabled   => JSON::true,
    CloudWatchMetricsEnabled => JSON::true,
    MetricName               => $metric_name,
    }
    if !defined $config;

  # Preserve simple visibility shorthand as well as native and JSON hashes.
  if ( !ref $config && $config !~ /\A\s*\{/xsm ) {
    my %visibility;

    foreach my $pair ( split /,/xsm, $config ) {
      my ( $key, $value ) = split /=/xsm, $pair, 2;

      if ( $key eq 'MetricName' && defined $value ) {
        $visibility{$key} = $value;
      }
      elsif ( $key =~ /\A(?:SampledRequestsEnabled|CloudWatchMetricsEnabled)\z/xsm
        && defined $value
        && $value =~ /\A(?:true|false)\z/xsm ) {
        $visibility{$key} = $value eq 'true' ? JSON::true : JSON::false;
      }
      else {
        croak 'ERROR: invalid visibility_config shorthand';
      }
    }

    $config = \%visibility;
  }

  $config = decode_json($config)
    if !ref $config;

  croak 'ERROR: visibility_config must be a hash'
    if !ref $config || reftype($config) ne 'HASH';

  return $config;
}

########################################################################
sub _web_acl_parameters {
########################################################################
  my (%args) = @_;

  my ( $scope, $name, $rules, $default_action, $visibility_config, $description, $metric_name )
    = @args{qw(scope name rules default_action visibility_config description metric_name)};

  $scope       //= 'REGIONAL';
  $description //= sprintf 'Web acl %s', $name;
  $metric_name //= 'app-FargateStack';

  return {
    Name             => $name,
    Scope            => $scope,
    DefaultAction    => _default_action($default_action),
    VisibilityConfig => _visibility_config( $visibility_config, $metric_name ),
    Description      => $description,
    Rules            => check_rules($rules),
  };
}

########################################################################
sub create_web_acl {
########################################################################
  my ( $self, %args ) = @_;

  return $self->_request( 'CreateWebACL', _web_acl_parameters(%args), $args{query} );
}

########################################################################
sub update_web_acl {
########################################################################
  my ( $self, %args ) = @_;

  my $parameters = _web_acl_parameters(%args);
  @{$parameters}{qw(Id LockToken)} = @args{qw(id lock_token)};

  # UpdateWebACL replaces the complete mutable configuration. Retain
  # settings that App::FargateStack does not express in YAML.
  my $web_acl = $args{web_acl} // {};

  foreach my $key (
    qw(
    AnalyticsConfig ApplicationConfig AssociationConfig CaptchaConfig ChallengeConfig CustomResponseBodies
    DataProtectionConfig MonetizationConfig OnSourceDDoSProtectionConfig TokenDomains
    )
  ) {
    $parameters->{$key} = $web_acl->{$key}
      if exists $web_acl->{$key} && defined $web_acl->{$key};
  }

  return $self->_request( 'UpdateWebACL', $parameters, $args{query} );
}

########################################################################
sub get_web_acl {
########################################################################
  my ( $self, %args ) = @_;

  my ( $scope, $name, $id, $query ) = @args{qw(scope name id query)};

  $scope //= 'REGIONAL';

  return $self->_request( 'GetWebACL', { Id => $id, Name => $name, Scope => $scope }, $query );
}

########################################################################
sub associate_web_acl {
########################################################################
  my ( $self, $web_acl_arn, $resource_arn ) = @_;

  return $self->_request( 'AssociateWebACL', { WebACLArn => $web_acl_arn, ResourceArn => $resource_arn } );
}

########################################################################
sub list_resources_for_web_acl {
########################################################################
  my ( $self, $web_acl_arn, $query ) = @_;

  return $self->_request( 'ListResourcesForWebACL', { WebACLArn => $web_acl_arn }, $query );
}

1;
