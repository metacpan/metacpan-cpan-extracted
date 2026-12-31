package App::FargateStack::Builder::Certificate;

use strict;
use warnings;

use Carp;
use File::Basename qw(basename);
use Time::HiRes qw(sleep);

use App::FargateStack::Constants;
use App::FargateStack::Ownership qw(owner_tag certificate_arn retain_resource);

use Role::Tiny;

########################################################################
sub build_certificate {
########################################################################
  my ( $self, $task_name ) = @_;

  my ( $config, $dryrun, $tasks ) = $self->common_args(qw(config dryrun tasks));

  my $domain    = $config->{domain};
  my $saved_arn = $tasks->{$task_name}->{certificate_arn};
  my $arn       = certificate_arn( $config, $tasks->{$task_name} );

  retain_resource( $config->{certificate} // {}, $TRUE );

  my $acm = $self->fetch_acm( domain => $domain );

  my $cert = $self->certificate_exists(
    acm       => $acm,
    tasks     => $tasks,
    task_name => $task_name,
    domain    => $domain,
  );

  if ( $cert || $arn ) {
    $arn //= $cert->{CertificateArn};

    $self->log_info( 'certificate: [%s] using certificate [%s], status: [%s]',
      $domain, $arn, $cert ? ( $cert->{Status} // 'unknown' ) : 'unknown' );
    $self->inc_existing_resources( certificate => $arn );
  }
  else {
    $self->log_warn( 'certificate: certificate for [%s] will be created...%s', $domain, $dryrun );

    $self->inc_required_resources(
      certificate => sub {
        return $tasks->{$task_name}->{certificate_arn} // 'arn:???';
      }
    );
  }

  # Resolve public DNS before requesting a new certificate for a private ALB.
  if ( !$arn || ( $cert && ( $cert->{Status} // q{} ) eq 'PENDING_VALIDATION' ) ) {
    _certificate_validation_zone( $self, $domain );
  }

  return
    if $dryrun;

  if ( !$arn ) {
    my $owner = owner_tag($config);

    $arn = $acm->request_certificate( undef, undef, [ { Key => 'CreatedBy', Value => $owner } ] );
    $acm->check_result( message => 'ERROR: could not create certificate for: [%s]', $domain );

    croak sprintf 'ERROR: no certificate ARN returned for [%s]', $domain
      if !$arn;

    $config->{certificate}->{owner} = $owner;
  }

  # Persist the ARN before waiting for validation.
  my $previous = $config->{certificate}->{arn};
  $config->{certificate}->{arn}           = $arn;
  $tasks->{$task_name}->{certificate_arn} = $arn;
  $config->{certificate_arn}              = $arn
    if exists $config->{certificate_arn};

  $self->update_config
    if !$saved_arn || $saved_arn ne $arn || !$previous || $previous ne $arn;

  $self->_wait_for_certificate( $acm, $arn, $domain );

  return;
}

########################################################################
sub _wait_for_certificate {
########################################################################
  my ( $self, $acm, $arn, $domain ) = @_;

  my $dns_submitted;
  my $tries = $ACM_POLL_MAX_TRIES;

  $self->log_info( 'certificate: waiting for issuance of [%s]', $arn );

  while ( $tries-- > 0 ) {
    my $certificate = $acm->describe_certificate( $arn, 'Certificate' );

    my $found = $acm->check_result(
      message => 'ERROR: could not describe certificate [%s]',
      params  => [$arn],
      regexp  => qr/ResourceNotFoundException/xsm,
    );

    if ( $found && $certificate ) {
      my $status = $certificate->{Status} // q{};

      if ( $status eq 'ISSUED' ) {
        $self->log_info( 'certificate: [%s] issued', $arn );

        return;
      }

      croak sprintf 'ERROR: certificate [%s] has status [%s]%s', $arn, $status || 'unknown',
        $certificate->{FailureReason} ? sprintf ' (%s)', $certificate->{FailureReason} : q{}
        if $status ne 'PENDING_VALIDATION';

      if ( !$dns_submitted ) {
        my ($validation) = grep { ( $_->{DomainName} // q{} ) eq $domain } @{ $certificate->{DomainValidationOptions} // [] };

        croak sprintf 'ERROR: certificate [%s] is not configured for DNS validation', $arn
          if $validation && $validation->{ValidationMethod} && $validation->{ValidationMethod} ne 'DNS';

        my $record = $validation ? $validation->{ResourceRecord} : undef;

        if ( $record && $record->{Name} && ( $record->{Type} // q{} ) eq 'CNAME' && $record->{Value} ) {
          $self->_submit_certificate_validation($record);

          $dns_submitted = $TRUE;
          $self->log_info( 'certificate: DNS validation record submitted for [%s]; waiting for issuance', $domain );
        }
      }
    }

    $self->log_info( 'certificate: still waiting for [%s]%s', $domain, $dns_submitted ? ' (DNS submitted)' : q{} )
      if $tries && $tries % 12 == 0;

    sleep $ACM_REQUEST_SLEEP_TIME
      if $tries;
  }

  croak sprintf 'ERROR: timed out waiting for certificate [%s] to be issued; rerun apply to resume validation', $arn;
}

########################################################################
sub _submit_certificate_validation {
########################################################################
  my ( $self, $record ) = @_;

  my ( $name, $type, $value ) = @{$record}{qw(Name Type Value)};

  my $change_batch = {
    ChangeBatch => {
      Changes => [
        { Action            => 'UPSERT',
          ResourceRecordSet => {
            Name            => $name,
            Type            => $type,
            TTL             => 300,
            ResourceRecords => [ { Value => $value } ],
          }
        }
      ]
    }
  };

  my $route53 = $self->fetch_route53();

  my $zone_id = _certificate_validation_zone( $self, $self->get_config->{domain} );

  $route53->change_resource_record_sets( $zone_id, $change_batch );
  $route53->check_result( message => 'ERROR: could not insert certificate DNS validation record' );

  return;
}

########################################################################
sub _certificate_validation_zone {
########################################################################
  my ( $self, $domain ) = @_;

  my $config  = $self->get_config;
  my $dns     = $config->{route53} // {};
  my $zone_id = $dns->{validation_zone_id};

  return
    if !$zone_id && ( ( $config->{alb} // {} )->{type} // 'public' ) eq 'public';

  my $route53 = $self->fetch_route53;

  if ( !$zone_id ) {
    my $zones = $route53->find_hosted_zone( $domain, 'public' );
    $route53->check_result( message => 'ERROR: could not discover public certificate validation zone' );

    croak sprintf
      'ERROR: no public DNS zone for certificate validation of [%s]; specify an issued certificate or route53.validation_zone_id',
      $domain
      if !$zones || !@{$zones};

    $zone_id = basename( $zones->[0]->{Id} );
  }

  $route53->validate_hosted_zone( zone_id => $zone_id, domain => $domain, alb_type => 'public' );
  $dns->{validation_zone_id} = $zone_id;
  $config->{route53}         = $dns;

  return $zone_id;
}

########################################################################
sub certificate_exists {
########################################################################
  my ( $self, %args ) = @_;

  my ( $acm, $task_name, $domain, $tasks ) = @args{qw(acm task_name domain tasks)};

  my $config = $self->get_config;

  $acm    //= $self->fetch_acm;
  $tasks  //= $config->{tasks};
  $domain //= $config->{domain} // $tasks->{$task_name}->{domain};

  my $arn = certificate_arn( $config, $tasks->{$task_name} );

  my $certificates = $acm->list_certificates;
  $acm->check_result( message => 'ERROR: could not list certificates' );

  my @matches = grep { $arn ? $arn eq $_->{CertificateArn} : $domain eq $_->{DomainName} } @{ $certificates // [] };

  if ( @matches > 1 ) {
    my @issued = grep { ( $_->{Status} // q{} ) eq 'ISSUED' } @matches;

    @matches = @issued
      if @issued == 1;

    croak sprintf 'ERROR: multiple certificates match [%s]; specify certificate_arn', $domain
      if @matches > 1;
  }

  my ($cert) = @matches;

  return
    if !$cert;

  $tasks->{$task_name}->{certificate_arn} = $cert->{CertificateArn};

  return $cert;
}

1;
