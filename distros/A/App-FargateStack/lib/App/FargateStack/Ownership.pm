package App::FargateStack::Ownership;

use strict;
use warnings;

use Carp;
use Exporter qw(import);
use List::Util qw(any);

our @EXPORT_OK = qw(owner_tag has_owner_tag resource_boolean retain_resource certificate_arn arn_in_scope);

########################################################################
sub owner_tag {
########################################################################
  my ($config) = @_;

  my $name = ( $config->{app} // {} )->{name};

  croak 'ERROR: app.name is required for resource ownership'
    if !defined $name || !length $name;

  return sprintf 'App::FargateStack:%s', $name;
}

########################################################################
sub has_owner_tag {
########################################################################
  my ( $config, $tags ) = @_;

  my $owner = owner_tag($config);

  return any { ( $_->{Key} // q{} ) eq 'CreatedBy' && ( $_->{Value} // q{} ) eq $owner } @{ $tags // [] };
}

########################################################################
sub resource_boolean {
########################################################################
  my ( $resource, $field, $default ) = @_;

  my $value = $resource->{$field};

  return $default
    if !defined $value;

  return 1
    if "$value" =~ /\A(?:1|true)\z/xsmi;

  return 0
    if "$value" =~ /\A(?:0|false)\z/xsmi;

  croak sprintf 'ERROR: %s must be true or false', $field;
}

########################################################################
sub retain_resource {
########################################################################
  my ( $resource, $default ) = @_;

  return resource_boolean( $resource, 'retain', $default );
}

########################################################################
sub arn_in_scope {
########################################################################
  my ( $config, $arn, $service ) = @_;

  my ( undef, undef, $actual_service, $region, $account ) = split /:/xsm, $arn // q{};

  return
    if !defined $actual_service || $actual_service ne $service || !defined $account || !defined $region;

  return
    if defined $config->{account} && $account ne $config->{account};

  return
    if defined $config->{region} && $region ne $config->{region};

  return 1;
}

########################################################################
sub certificate_arn {
########################################################################
  my ( $config, $task ) = @_;

  return ( $config->{certificate} // {} )->{arn} // $task->{certificate_arn} // $config->{certificate_arn};
}

1;
