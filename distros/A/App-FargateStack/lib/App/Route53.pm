package App::Route53;

use strict;
use warnings;

use Amazon::API::Route53;
use Carp;
use JSON;
use List::Util qw(any);
use App::FargateStack::Constants;

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

use parent 'App::Command';

__PACKAGE__->follow_best_practice;

__PACKAGE__->mk_accessors(
  qw(
    elbv2
    hosted_zone_id
    change_batch
    unlink
  )
);

########################################################################
sub _api_class { return 'Amazon::API::Route53'; }
########################################################################

########################################################################
sub get_hosted_zone {
########################################################################
  my ( $self, $zone_id ) = @_;

  $zone_id //= $self->get_hosted_zone_id;

  return $self->_request( 'GetHostedZone', { Id => $zone_id } );
}

########################################################################
sub create_alias {
########################################################################
  my ( $self, %args ) = @_;

  my ( $elb, $zone_id, $domain ) = @args{qw(elb zone_id domain)};

  my ( $alb_dns_name, $alb_zone_id ) = @args{qw(alb_dns_name alb_zone_id)};

  $zone_id //= $self->get_hosted_zone_id;

  die "zone_id is a required argument\n"
    if !$zone_id;

  die "domain is a required argument\n"
    if !$domain;

  my $change_batch = {
    ChangeBatch => {
      Changes => [
        { Action            => 'UPSERT',
          ResourceRecordSet => {
            Name        => $domain,
            Type        => 'A',
            AliasTarget => {
              HostedZoneId         => $alb_zone_id,
              DNSName              => $alb_dns_name,
              EvaluateTargetHealth => JSON::false,
            }
          }
        }
      ]
    }
  };

  return $self->change_resource_record_sets( $zone_id, $change_batch );
}

########################################################################
sub change_resource_record_sets {
########################################################################
  my ( $self, $zone_id, $change_batch ) = @_;

  $zone_id //= $self->get_hosted_zone_id;

  $change_batch //= $self->get_change_batch;

  die "usage: change_resource_record_sets(zone-id, change-batch)\n"
    if !$zone_id || !$change_batch;

  return $self->_request( 'ChangeResourceRecordSets', { %{$change_batch}, HostedZoneId => $zone_id } );
}

########################################################################
sub list_hosted_zones {
########################################################################
  my ( $self, $zone_id ) = @_;

  my $result = $self->_request( 'ListHostedZones', {} );

  return $result
    if !$result || !$zone_id;

  my @zones = grep { $_->{Id} eq "/hostedzone/$zone_id" } @{ $result->{HostedZones} // [] };

  return \@zones;
}

########################################################################
sub _normalize_dns_name {
########################################################################
  my ($name) = @_;

  $name //= q{};
  $name =~ s/[.]\z//xsm;

  return lc $name;
}

########################################################################
sub domain_matches_zone {
########################################################################
  my ( $self, $domain, $zone_name ) = @_;

  $domain    = _normalize_dns_name($domain);
  $zone_name = _normalize_dns_name($zone_name);

  return $FALSE
    if !$domain || !$zone_name;

  return $domain =~ /(?:\A|[.])\Q$zone_name\E\z/xsm ? $TRUE : $FALSE;
}

########################################################################
sub validate_hosted_zone {
########################################################################
  my ( $self, %args ) = @_;

  my ( $zone_id, $domain, $alb_type, $vpc_id ) = @args{qw(zone_id domain alb_type vpc_id)};

  my $zone = $self->list_hosted_zones($zone_id);
  $self->check_result( message => 'ERROR: could not list hosted zones' );

  die sprintf "invalid zone_id: [%s]\n", $zone_id
    if !$zone || !@{$zone};

  $zone = $zone->[0];

  my $zone_name = $zone->{Name};

  my $zone_type = $zone->{Config}->{PrivateZone} ? 'private' : 'public';

  die sprintf "your domain [%s] cannot be configured in [%s]'s zone (%s)\n", $domain, $zone_name, $zone_id
    if !$self->domain_matches_zone( $domain, $zone_name );

  die sprintf "your ALB type [%s] is not compatible with the hosted zone %s (%s)\n", $alb_type, $zone_id, $zone_type
    if $zone_type ne $alb_type;

  if ( $zone_type eq 'private' && $vpc_id ) {
    my $details = $self->get_hosted_zone($zone_id);
    $self->check_result( message => 'ERROR: could not inspect hosted zone [%s]', $zone_id );

    my $region = $self->region;

    croak sprintf 'Private hosted zone [%s] is not associated with VPC [%s] in [%s]', $zone_id, $vpc_id, $region
      if !any { ( $_->{VPCId} // q{} ) eq $vpc_id && ( $_->{VPCRegion} // q{} ) eq $region } @{ $details->{VPCs} // [] };
  }

  return $zone;
}

########################################################################
sub find_hosted_zone {
########################################################################
  my ( $self, $domain, $type ) = @_;

  die "usage: find_hosted_zone(domain, public|private)\n"
    if !$domain;

  $type //= 'public';

  my $private = $type eq 'public' ? $FALSE : $TRUE;

  my $result = $self->list_hosted_zones;

  return
    if !$result;

  my @zones = sort { length( _normalize_dns_name( $b->{Name} ) ) <=> length( _normalize_dns_name( $a->{Name} ) ) }
    grep { $self->domain_matches_zone( $domain, $_->{Name} ) && ( $_->{Config}->{PrivateZone} ? $TRUE : $FALSE ) == $private }
    @{ $result->{HostedZones} // [] };

  return []
    if !@zones;

  my $best = _normalize_dns_name( $zones[0]->{Name} );

  my @matches = grep { _normalize_dns_name( $_->{Name} ) eq $best } @zones;

  croak sprintf 'Multiple %s hosted zones match [%s]; specify zone_id (%s)', $type, $domain,
    join q{, }, map { $_->{Id} } @matches
    if @matches > 1;

  return \@matches;
}

########################################################################
sub list_resource_record_sets {
########################################################################
  my ( $self, $zone_id, $query ) = @_;

  croak "usage: list_resource_record_set(zone-id, [query])\n"
    if !$zone_id;

  return $self->_request( 'ListResourceRecordSets', { HostedZoneId => $zone_id }, $query );
}

########################################################################
sub find_address_records {
########################################################################
  my ( $self, $zone_id, $domain_name ) = @_;

  my $records = $self->list_resource_record_sets( $zone_id, 'ResourceRecordSets' );

  return
    if !$records;

  my $name = _normalize_dns_name($domain_name);

  return [ grep { _normalize_dns_name( $_->{Name} ) eq $name && $_->{Type} =~ /\A(?:A|AAAA|CNAME)\z/xsm } @{$records} ];
}

########################################################################
sub find_alias_record {
########################################################################
  my ( $self, %args ) = @_;

  my ( $zone_id, $dns_name, $domain_name ) = @args{qw(zone_id dns_name domain_name)};

  my $records = $self->list_resource_record_sets( $zone_id, 'ResourceRecordSets' );

  return
    if !$records;

  my $name   = _normalize_dns_name($domain_name);
  my $target = _normalize_dns_name($dns_name);

  return []
    if !$name || !$target;

  my @aliases = grep {
         _normalize_dns_name( $_->{Name} ) eq $name
      && $_->{Type} eq 'A'
      && $_->{AliasTarget}
      && _normalize_dns_name( $_->{AliasTarget}->{DNSName} ) eq $target
  } @{$records};

  return \@aliases;
}

1;
