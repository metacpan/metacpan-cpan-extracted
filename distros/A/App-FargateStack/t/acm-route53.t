#!/usr/bin/env perl

use strict;
use warnings;

use App::ACM;
use App::Route53;
use App::FargateStack::Builder::Certificate;
use App::FargateStack::Constants;
use English qw(-no_match_vars);
use JSON;
use Test::More;

my $domain      = 'web.example.com';
my $arn         = 'arn:aws:acm:us-east-1:123456789012:certificate/example';
my $zone_id     = 'ZEXAMPLE';
my $dns_name    = 'example.us-east-1.elb.amazonaws.com';
my $validation  = { Name => "_token.$domain.", Type => 'CNAME', Value => '_token.acm-validations.aws.' };
my $certificate = {
  CertificateArn          => $arn,
  DomainName              => $domain,
  Status                  => 'PENDING_VALIDATION',
  DomainValidationOptions => [ { DomainName => $domain, ResourceRecord => $validation } ],
};
my $public  = { Id => "/hostedzone/$zone_id", Name => 'example.com.', Config => { PrivateZone => JSON::false } };
my $private = { Id => '/hostedzone/ZPRIVATE', Name => 'example.com.', Config => { PrivateZone => JSON::true } };
my $alias   = {
  Name        => "$domain.",
  Type        => 'A',
  AliasTarget => { DNSName => "$dns_name.", HostedZoneId => 'ZELB', EvaluateTargetHealth => JSON::false },
};

my ( @calls, @clients, @credentials, @descriptions );
my %response = (
  ListCertificates       => { CertificateSummaryList => [ { CertificateArn => $arn, DomainName => $domain } ] },
  DescribeCertificate    => { Certificate            => $certificate },
  RequestCertificate     => { CertificateArn         => $arn },
  DeleteCertificate      => {},
  ListTagsForCertificate => { Tags        => [ { Key => 'CreatedBy', Value => 'App::FargateStack:web' } ] },
  ListHostedZones        => { HostedZones => [ $public, $private ] },
  GetHostedZone          => { HostedZone  => $public },
  ListResourceRecordSets => {
    ResourceRecordSets =>
      [ { Name => "$domain.", Type => 'TXT', TTL => 300, ResourceRecords => [ { Value => '"example"' } ] }, $alias, ]
  },
  ChangeResourceRecordSets => { ChangeInfo => { Id => '/change/CEXAMPLE', Status => 'PENDING' } },
);

########################################################################
sub respond {
########################################################################
  my ( $operation, $params ) = @_;

  push @calls, [ $operation, $params ];

  my $result = $operation eq 'DescribeCertificate' && @descriptions ? shift @descriptions : $response{$operation};

  die $result
    if !ref $result;

  return $result;
}

{

  package Local::Builder;

  sub new {
    my ( $class, $acm, $route53 ) = @_;

    return bless {
      config  => { domain => 'web.example.com', app => { name => 'web' } },
      tasks   => { web    => {} },
      acm     => $acm,
      route53 => $route53,
    }, $class;
  }

  sub common_args {
    my ( $self, @keys ) = @_;

    return map { $self->{$_} } @keys;
  }

  sub get_config            { return shift->{config}; }
  sub update_config         { my ($self) = @_; push @{ $self->{saved} }, $self->{tasks}->{web}->{certificate_arn}; return; }
  sub _wait_for_certificate { return App::FargateStack::Builder::Certificate::_wait_for_certificate(@_); }
  sub _submit_certificate_validation { return App::FargateStack::Builder::Certificate::_submit_certificate_validation(@_); }
  sub fetch_acm                      { return shift->{acm}; }
  sub fetch_route53                  { return shift->{route53}; }
  sub certificate_exists             { return App::FargateStack::Builder::Certificate::certificate_exists(@_); }
  sub inc_required_resources         { return; }
  sub inc_existing_resources         { return; }
  sub log_info                       { return; }
  sub log_warn                       { return; }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %params ) = @_;

    push @credentials, \%params;

    return bless {}, $class;
  };

  local *Amazon::API::ACM::new = sub {
    my ( $class, %params ) = @_;

    push @clients, [ $class, \%params ];

    return bless {}, $class;
  };

  local *Amazon::API::Route53::new = sub {
    my ( $class, %params ) = @_;

    push @clients, [ $class, \%params ];

    return bless {}, $class;
  };

  local *Amazon::API::ACM::ListTagsForCertificate       = sub { return respond( 'ListTagsForCertificate',   $_[1] ); };
  local *Amazon::API::ACM::ListCertificates             = sub { return respond( 'ListCertificates',         $_[1] ); };
  local *Amazon::API::ACM::DescribeCertificate          = sub { return respond( 'DescribeCertificate',      $_[1] ); };
  local *Amazon::API::ACM::RequestCertificate           = sub { return respond( 'RequestCertificate',       $_[1] ); };
  local *Amazon::API::ACM::DeleteCertificate            = sub { return respond( 'DeleteCertificate',        $_[1] ); };
  local *Amazon::API::Route53::ListHostedZones          = sub { return respond( 'ListHostedZones',          $_[1] ); };
  local *Amazon::API::Route53::GetHostedZone            = sub { return respond( 'GetHostedZone',            $_[1] ); };
  local *Amazon::API::Route53::ListResourceRecordSets   = sub { return respond( 'ListResourceRecordSets',   $_[1] ); };
  local *Amazon::API::Route53::ChangeResourceRecordSets = sub { return respond( 'ChangeResourceRecordSets', $_[1] ); };

  local *App::ACM::execute     = sub { die 'unexpected AWS CLI invocation'; };
  local *App::Route53::execute = sub { die 'unexpected AWS CLI invocation'; };

  my $acm     = App::ACM->new( profile => 'sandbox', region => 'us-east-1', domain => $domain );
  my $route53 = App::Route53->new( profile => 'dns', region => 'us-east-1', hosted_zone_id => $zone_id );

  subtest 'native ACM requests' => sub {
    is_deeply $acm->list_certificates, $response{ListCertificates}->{CertificateSummaryList}, 'certificate summaries';
    is_deeply $calls[-1],              [ ListCertificates => {} ],                            'native list request';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'ACM credentials';
    is $clients[-1]->[1]->{use_paginator}, 1, 'automatic pagination';

    is $acm->request_certificate, $arn, 'certificate ARN';
    is_deeply $calls[-1], [ RequestCertificate => { DomainName => $domain, ValidationMethod => 'DNS' } ],
      'default DNS validation';

    is_deeply $acm->describe_certificate( $arn, 'Certificate' ), $certificate,   'certificate details';
    is_deeply $calls[-1], [ DescribeCertificate => { CertificateArn => $arn } ], 'describe request';

    ok $acm->delete_certificate($arn), 'delete certificate';
    is_deeply $calls[-1], [ DeleteCertificate => { CertificateArn => $arn } ], 'delete request';

    my $tags = $acm->list_tags_for_certificate($arn);
    is_deeply $tags,      $response{ListTagsForCertificate}->{Tags},                'ACM tags';
    is_deeply $calls[-1], [ ListTagsForCertificate => { CertificateArn => $arn } ], 'native tag request';
    is scalar @clients, 1, 'client reused';

    $response{ListCertificates} = "AccessDeniedException\n";
    ok !defined $acm->list_certificates, 'list failure';
    like $acm->get_error, qr/AccessDeniedException/sm, 'underlying error retained';
    $response{ListCertificates} = { CertificateSummaryList => [] };
    is_deeply $acm->list_certificates, [], 'empty certificate list';
  };

  subtest 'native Route53 discovery' => sub {
    is_deeply $route53->list_hosted_zones, { HostedZones => [ $public, $private ] },        'unfiltered response';
    is_deeply $credentials[-1],            { profile     => 'dns', region => 'us-east-1' }, 'separate DNS credentials';
    is $clients[-1]->[1]->{use_paginator}, 1, 'hosted zone pagination';

    is_deeply $route53->list_hosted_zones($zone_id),            [$public],                'select zone ID';
    is_deeply $route53->find_hosted_zone( $domain, 'public' ),  [$public],                'public zone';
    is_deeply $route53->find_hosted_zone( $domain, 'private' ), [$private],               'private zone';
    is_deeply $route53->get_hosted_zone,                        $response{GetHostedZone}, 'configured hosted zone';
    is_deeply $calls[-1], [ GetHostedZone => { Id => $zone_id } ],                        'native hosted zone ID';

    is_deeply $route53->validate_hosted_zone( zone_id => $zone_id, domain => $domain, alb_type => 'public' ),
      $public, 'validate configured zone';

    is_deeply $route53->find_alias_record( zone_id => $zone_id, domain_name => $domain, dns_name => $dns_name ),
      [$alias], 'match alias rather than TXT record';
    is_deeply $calls[-1], [ ListResourceRecordSets => { HostedZoneId => $zone_id } ], 'native record discovery';

    $response{ListResourceRecordSets} = "AccessDenied\n";
    ok !defined $route53->find_alias_record( zone_id => $zone_id, domain_name => $domain, dns_name => $dns_name ),
      'record lookup failure';
    is $route53->get_last_result, q{}, 'previous response cleared';
    eval { $route53->check_result; };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'lookup error propagated';
    $response{ListResourceRecordSets} = { ResourceRecordSets => [] };
    is_deeply $route53->find_alias_record( zone_id => $zone_id, domain_name => $domain, dns_name => $dns_name ), [],
      'no matching alias';
  };

  subtest 'native DNS change batches' => sub {
    ok $route53->create_alias( domain => $domain, alb_dns_name => $dns_name, alb_zone_id => 'ZELB' ), 'create alias';
    is_deeply $calls[-1],
      [
      ChangeResourceRecordSets => {
        HostedZoneId => $zone_id,
        ChangeBatch  => {
          Changes => [
            { Action            => 'UPSERT',
              ResourceRecordSet => {
                Name        => $domain,
                Type        => 'A',
                AliasTarget => { HostedZoneId => 'ZELB', DNSName => $dns_name, EvaluateTargetHealth => JSON::false },
              },
            }
          ]
        },
      }
      ],
      'native alias batch';

    my $batch = { ChangeBatch => { Changes => [ { Action => 'DELETE', ResourceRecordSet => $alias } ] } };
    $route53->set_change_batch($batch);
    ok $route53->change_resource_record_sets, 'configured zone and batch';
    is_deeply $calls[-1], [ ChangeResourceRecordSets => { %{$batch}, HostedZoneId => $zone_id } ], 'native delete batch';
    ok !exists $batch->{HostedZoneId}, 'original batch not modified';
  };

  local *App::FargateStack::Builder::Certificate::sleep = sub { return; };

  subtest 'private HTTPS certificate validation' => sub {
    my $builder = Local::Builder->new( $acm, $route53 );
    $builder->{config}->{alb} = { type => 'private' };
    $builder->{config}->{route53} = { zone_id => 'ZPRIVATE' };
    $route53->set_hosted_zone_id('ZPRIVATE');

    @calls = ();
    $builder->_submit_certificate_validation($validation);

    is $calls[-1]->[0], 'ChangeResourceRecordSets', 'validation submitted';
    is $calls[-1]->[1]->{HostedZoneId}, $zone_id, 'public zone used for ACM';
    is $route53->get_hosted_zone_id, 'ZPRIVATE', 'private alias zone unchanged';
    is $builder->{config}->{route53}->{validation_zone_id}, $zone_id, 'validation zone saved';

    $builder->{config}->{route53}->{validation_zone_id} = 'ZPRIVATE';
    @calls = ();
    eval { $builder->_submit_certificate_validation($validation); };
    like $EVAL_ERROR, qr/not compatible/sm, 'private validation zone rejected';
    ok !scalar(grep { $_->[0] eq 'ChangeResourceRecordSets' } @calls), 'no DNS mutation';
    $route53->set_hosted_zone_id($zone_id);
  };

  subtest 'certificate builder DNS validation' => sub {
    my $builder = Local::Builder->new( $acm, $route53 );

    $response{ListCertificates} = { CertificateSummaryList => [] };

    @calls = ();
    $builder->{dryrun} = 1;
    App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' );
    is_deeply \@calls, [ [ ListCertificates => {} ] ], 'plan does not request certificate';

    my $issued  = { %{$certificate}, Status                  => 'ISSUED' };
    my $pending = { %{$certificate}, DomainValidationOptions => [] };

    @descriptions = (
      "ResourceNotFoundException\n",
      { Certificate => $pending },
      { Certificate => $certificate },
      { Certificate => $certificate },
      { Certificate => $issued },
    );

    @calls = ();
    $builder->{dryrun} = 0;
    App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' );

    is_deeply [ map { $_->[0] } @calls ],
      [
      qw(ListCertificates RequestCertificate DescribeCertificate DescribeCertificate DescribeCertificate ChangeResourceRecordSets DescribeCertificate DescribeCertificate)
      ], 'certificate validation flow waits for issuance';
    my ($dns_call) = grep { $_->[0] eq 'ChangeResourceRecordSets' } @calls;
    is_deeply $dns_call,
      [
      ChangeResourceRecordSets => {
        HostedZoneId => $zone_id,
        ChangeBatch  => {
          Changes => [
            { Action            => 'UPSERT',
              ResourceRecordSet => {
                Name            => $validation->{Name},
                Type            => 'CNAME',
                TTL             => 300,
                ResourceRecords => [ { Value => $validation->{Value} } ],
              },
            }
          ]
        },
      }
      ],
      'native certificate DNS record';
    is $builder->{tasks}->{web}->{certificate_arn}, $arn, 'certificate ARN stored';
    is_deeply $builder->{saved}, [$arn], 'certificate ARN persisted';
    my ($request) = grep { $_->[0] eq 'RequestCertificate' } @calls;
    is_deeply $request->[1]->{Tags}, [ { Key => 'CreatedBy', Value => 'App::FargateStack:web' } ], 'new certificate tagged';
    is $builder->{config}->{certificate}->{arn},   $arn,                    'certificate retained in stack configuration';
    is $builder->{config}->{certificate}->{owner}, 'App::FargateStack:web', 'creation provenance recorded';

    $response{ListCertificates}
      = { CertificateSummaryList => [ { CertificateArn => $arn, DomainName => $domain, Status => 'PENDING_VALIDATION' } ] };

    $builder           = Local::Builder->new( $acm, $route53 );
    $builder->{dryrun} = 1;
    @calls             = ();
    App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' );
    is_deeply [ map { $_->[0] } @calls ], ['ListCertificates'], 'plan does not resume validation';

    $builder      = Local::Builder->new( $acm, $route53 );
    @descriptions = ( { Certificate => $certificate }, { Certificate => $issued } );
    @calls        = ();
    App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' );
    is_deeply [ map { $_->[0] } @calls ],
      [qw(ListCertificates DescribeCertificate ChangeResourceRecordSets DescribeCertificate)],
      'resume pending certificate without requesting another';
    is_deeply $builder->{saved}, [$arn], 'recovered ARN persisted';

    $response{ListCertificates}->{CertificateSummaryList}->[0]->{Status} = 'ISSUED';
    @descriptions                                                        = ( { Certificate => $issued } );
    @calls                                                               = ();
    App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' );
    is_deeply [ map { $_->[0] } @calls ], [qw(ListCertificates DescribeCertificate)],
      'issued certificate reused without DNS writes';

    @descriptions = ( { Certificate => { %{$certificate}, Status => 'FAILED', FailureReason => 'CAA_ERROR' } } );
    @calls        = ();
    eval { App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' ); };
    like $EVAL_ERROR, qr/FAILED.*CAA_ERROR/sm, 'terminal failure reported';
    is_deeply [ map { $_->[0] } @calls ], [qw(ListCertificates DescribeCertificate)], 'no write on terminal failure';

    $response{ListCertificates}    = { CertificateSummaryList => [] };
    $response{DescribeCertificate} = { Certificate            => $pending };
    @calls                         = ();
    eval { App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' ); };
    like $EVAL_ERROR, qr/timed out.*rerun apply/sm, 'bounded validation timeout';
    is scalar( grep { $_->[0] eq 'DescribeCertificate' } @calls ), $ACM_POLL_MAX_TRIES, 'poll attempts bounded';
    is scalar( grep { $_->[0] eq 'RequestCertificate' } @calls ), 0, 'known ARN not visible in list does not request duplicate';
    is $builder->{tasks}->{web}->{certificate_arn},               $arn, 'timeout preserves ARN';

    $response{ListCertificates} = "AccessDenied\n";
    @calls = ();
    eval { App::FargateStack::Builder::Certificate::build_certificate( $builder, 'web' ); };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'certificate discovery failure reported';
    is_deeply [ map { $_->[0] } @calls ], ['ListCertificates'], 'no certificate requested after error';
  };
}

done_testing;

1;
