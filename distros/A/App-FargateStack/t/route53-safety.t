#!/usr/bin/env perl

use strict;
use warnings;

use App::ElbV2;
use App::Route53;
use App::FargateStack::Builder;
use App::FargateStack::Init;
use App::FargateStack::Route53;
use English qw(-no_match_vars);
use JSON;
use Test::More;

my $domain = 'app.dev.example.com';
my $dns_name = 'example.us-east-1.elb.amazonaws.com';
my $alb_arn = 'arn:alb';

my $parent = { Id => '/hostedzone/ZPARENT', Name => 'example.com.', Config => { PrivateZone => JSON::false } };
my $child  = { Id => '/hostedzone/ZCHILD', Name => 'dev.example.com.', Config => { PrivateZone => JSON::false } };
my $private = { Id => '/hostedzone/ZPRIVATE', Name => 'dev.example.com.', Config => { PrivateZone => JSON::true } };
my $uk = { Id => '/hostedzone/ZUK', Name => 'example.co.uk.', Config => { PrivateZone => JSON::false } };

my $alias = {
  Name => "$domain.",
  Type => 'A',
  AliasTarget => {
    DNSName => "$dns_name.",
    HostedZoneId => 'ZELB',
    EvaluateTargetHealth => JSON::false,
  },
};

my $unrelated = { %{$alias}, AliasTarget => { %{ $alias->{AliasTarget} }, DNSName => 'other.elb.amazonaws.com.' } };
my $txt = { Name => "$domain.", Type => 'TXT', TTL => 300, ResourceRecords => [{ Value => '"verification"' }] };
my $ipv6 = { %{$alias}, Type => 'AAAA' };

my @calls;
my %response = (
  ListHostedZones => { HostedZones => [$parent, $uk, $private, $child] },
  GetHostedZone => { HostedZone => $child },
  ListResourceRecordSets => { ResourceRecordSets => [$txt, $unrelated, $ipv6, $alias] },
  DescribeLoadBalancers => { LoadBalancers => [{ LoadBalancerArn => $alb_arn, DNSName => $dns_name }] },
  ChangeResourceRecordSets => { ChangeInfo => { Id => '/change/CEXAMPLE', Status => 'PENDING' } },
);

########################################################################
sub respond {
########################################################################
  my ( $operation, $params ) = @_;

  push @calls, [ $operation, $params ];

  my $result = $response{$operation};

  die $result
    if !ref $result;

  return $result;
}

{
  package Local::Builder;

  sub new {
    my ( $class, $elb, $route53 ) = @_;

    return bless {
      elb => $elb,
      route53 => $route53,
      dryrun => 0,
      config => {
        domain => 'app.dev.example.com',
        vpc_id => 'vpc-sandbox',
        alb => { type => 'public', arn => 'arn:alb' },
        route53 => {},
      },
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun}; }
  sub fetch_elbv2 { return shift->{elb}; }
  sub get_elbv2 { return shift->{elb}; }
  sub fetch_route53 { return shift->{route53}; }
  sub get_http { return 'web'; }
  sub is_https { return 1; }
  sub command { return shift->{command} // 'plan'; }
  sub get_cache { return shift->{cache}; }
  sub select_route53_profile { return ( 'dns', 'command line' ); }
  sub route53_credentials { return ( profile => 'dns', no_profile => 0, credentials_prefix => q{} ); }
  sub set_route53_source { return; }
  sub log_warn { return; }
  sub log_info { return; }
  sub log_debug { return; }
  sub log_trace { return; }
  sub benchmark { return; }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub { return bless {}, shift; };
  local *Amazon::API::Route53::new = sub { return bless {}, shift; };
  local *Amazon::API::ELBv2::new = sub { return bless {}, shift; };
  local *Amazon::API::Route53::ListHostedZones = sub { return respond( 'ListHostedZones', $_[1] ); };
  local *Amazon::API::Route53::GetHostedZone = sub { return respond( 'GetHostedZone', $_[1] ); };
  local *Amazon::API::Route53::ListResourceRecordSets = sub { return respond( 'ListResourceRecordSets', $_[1] ); };
  local *Amazon::API::Route53::ChangeResourceRecordSets = sub { return respond( 'ChangeResourceRecordSets', $_[1] ); };
  local *Amazon::API::ELBv2::DescribeLoadBalancers = sub { return respond( 'DescribeLoadBalancers', $_[1] ); };
  local *App::Route53::execute = sub { die 'unexpected AWS CLI invocation'; };
  local *App::ElbV2::execute = sub { die 'unexpected AWS CLI invocation'; };

  my $route53 = App::Route53->new( profile => 'dns', region => 'us-east-1', hosted_zone_id => 'ZCHILD' );
  my $elb = App::ElbV2->new( profile => 'sandbox', region => 'us-east-1' );
  my $builder = Local::Builder->new( $elb, $route53 );

  subtest 'domain membership and most specific hosted zone' => sub {
    ok $route53->domain_matches_zone( 'example.com', 'example.com.' ), 'zone apex';
    ok $route53->domain_matches_zone( 'APP.Dev.Example.COM.', 'example.com' ), 'case and trailing dot';
    ok !$route53->domain_matches_zone( 'notexample.com', 'example.com' ), 'label boundary';
    ok !$route53->domain_matches_zone( 'example.com.evil.net', 'example.com' ), 'suffix boundary';
    ok !$route53->domain_matches_zone( 'app.exampleXcom', 'example.com' ), 'literal periods';

    is_deeply $route53->find_hosted_zone( $domain, 'public' ), [$child], 'delegated zone preferred';
    is_deeply $route53->find_hosted_zone( $domain, 'private' ), [$private], 'private zone';
    is_deeply $route53->find_hosted_zone( 'app.example.co.uk', 'public' ), [$uk], 'multi-label suffix';
    is_deeply $route53->find_hosted_zone( 'app.other.com', 'public' ), [], 'no matching zone';

    my $apex = { %{$child}, Name => "$domain.", Id => '/hostedzone/ZAPEX' };
    $response{ListHostedZones} = { HostedZones => [$parent, $child, $apex] };
    is_deeply $route53->find_hosted_zone($domain), [$apex], 'exact domain zone preferred';

    my $duplicate = { %{$child}, Id => '/hostedzone/ZDUPLICATE' };
    $response{ListHostedZones} = { HostedZones => [$parent, $child, $duplicate] };
    eval { $route53->find_hosted_zone($domain); };
    like $EVAL_ERROR, qr/Multiple public hosted zones.*specify zone_id/sm, 'ambiguous zone requires configuration';

    $response{ListHostedZones} = { HostedZones => [$parent, $child, $private, $uk] };
    is_deeply $route53->validate_hosted_zone( zone_id => 'ZCHILD', domain => $domain, alb_type => 'public' ), $child, 'explicit zone valid';

    eval { $route53->validate_hosted_zone( zone_id => 'ZPARENT', domain => 'example.com.evil.net', alb_type => 'public' ); };
    like $EVAL_ERROR, qr/cannot be configured/sm, 'invalid domain rejected';

    eval { $route53->validate_hosted_zone( zone_id => 'ZPRIVATE', domain => $domain, alb_type => 'public' ); };
    like $EVAL_ERROR, qr/not compatible/sm, 'wrong zone type rejected';

    eval { $route53->validate_hosted_zone( zone_id => 'ZMISSING', domain => $domain, alb_type => 'public' ); };
    like $EVAL_ERROR, qr/invalid zone_id/sm, 'unknown zone rejected';

    $response{GetHostedZone} = { HostedZone => $private, VPCs => [{ VPCId => 'vpc-prod', VPCRegion => 'us-east-1' }] };
    eval { $route53->validate_hosted_zone( zone_id => 'ZPRIVATE', domain => $domain, alb_type => 'private', vpc_id => 'vpc-sandbox' ); };
    like $EVAL_ERROR, qr/not associated with VPC.*vpc-sandbox/sm, 'wrong VPC rejected';

    push @{ $response{GetHostedZone}->{VPCs} }, { VPCId => 'vpc-sandbox', VPCRegion => 'us-west-2' };
    eval { $route53->validate_hosted_zone( zone_id => 'ZPRIVATE', domain => $domain, alb_type => 'private', vpc_id => 'vpc-sandbox' ); };
    like $EVAL_ERROR, qr/not associated/sm, 'wrong region rejected';

    push @{ $response{GetHostedZone}->{VPCs} }, { VPCId => 'vpc-sandbox', VPCRegion => 'us-east-1' };
    is_deeply $route53->validate_hosted_zone( zone_id => 'ZPRIVATE', domain => $domain, alb_type => 'private', vpc_id => 'vpc-sandbox' ), $private, 'associated VPC accepted';
  };

  subtest 'zone listing and discovery initialization' => sub {
    my @rows;

    local *App::FargateStack::Route53::easy_table = sub {
      my (%args) = @_;

      @rows = @{ $args{data} };

      return 'table';
    };

    is App::FargateStack::Route53::display_hosted_zones( $builder, $domain ), 'table', 'display matching zones';
    is_deeply [sort map { $_->{'Zone Id'} } @rows], [qw(ZCHILD ZPARENT ZPRIVATE)], 'display uses same membership';

    $route53->get_hosted_zone('ZPARENT');
    is_deeply $calls[-1], [ GetHostedZone => { Id => 'ZPARENT' } ], 'explicit zone overrides default';

    $route53->set_hosted_zone_id(undef);
    App::FargateStack::Init::_init_route53($builder);

    is $builder->{config}->{route53}->{zone_id}, 'ZCHILD', 'discovered most specific zone stored';
    is $route53->get_hosted_zone_id, 'ZCHILD', 'adapter synchronized';

    $builder->{config}->{alb}->{type} = 'private';
    $builder->{config}->{route53}->{zone_id} = undef;
    $builder->{cache} = 1;
    @calls = ();
    App::FargateStack::Init::_init_route53($builder);
    is $builder->{config}->{route53}->{zone_id}, 'ZPRIVATE', 'private HTTPS zone discovered';
    ok scalar(grep { $_->[0] eq 'GetHostedZone' } @calls), 'discovered private zone association checked despite cache';

    @calls = ();
    App::FargateStack::Init::_init_route53($builder);
    ok scalar(grep { $_->[0] eq 'GetHostedZone' } @calls), 'cached private zone association checked';

    $builder->{config}->{alb}->{type} = 'public';
    $builder->{config}->{route53}->{zone_id} = undef;
    {
      local *Local::Builder::is_https = sub { return 0; };
      App::FargateStack::Init::_init_route53($builder);
    }
    is $builder->{config}->{route53}->{zone_id}, 'ZCHILD', 'public HTTP zone discovered';

    $builder->{config}->{alb}->{type} = 'private';
    $builder->{config}->{route53}->{zone_id} = 'ZPRIVATE';
    $route53->set_hosted_zone_id('ZPRIVATE');
    $builder->{command} = 'destroy';
    @calls = ();
    App::FargateStack::Init::_init_route53($builder);
    ok !scalar(grep { $_->[0] eq 'GetHostedZone' } @calls), 'teardown does not require DNS visibility';
    $builder->{command} = 'plan';
    $builder->{cache} = 0;
    $builder->{config}->{alb}->{type} = 'public';
    $builder->{config}->{route53}->{zone_id} = 'ZCHILD';
    $route53->set_hosted_zone_id('ZCHILD');
  };

  subtest 'alias deletion selects the configured ALB' => sub {
    is_deeply $route53->find_alias_record(
      zone_id => 'ZCHILD', domain_name => uc($domain) . q{.}, dns_name => "$dns_name.",
    ), [$alias], 'normalized exact alias match';

    @calls = ();
    App::FargateStack::Builder::remove_alias_record( $builder, $alb_arn );

    is_deeply [map { $_->[0] } @calls],
      [qw(DescribeLoadBalancers ListResourceRecordSets ChangeResourceRecordSets)], 'ALB verified before deletion';

    is_deeply $calls[-1], [ ChangeResourceRecordSets => {
      HostedZoneId => 'ZCHILD',
      ChangeBatch => { Changes => [{ Action => 'DELETE', ResourceRecordSet => $alias }] },
    } ], 'only matching A alias deleted';

    $response{ListResourceRecordSets} = { ResourceRecordSets => [$txt, $unrelated, $ipv6] };
    @calls = ();
    App::FargateStack::Builder::remove_alias_record( $builder, $alb_arn );
    is_deeply [map { $_->[0] } @calls], [qw(DescribeLoadBalancers ListResourceRecordSets)], 'unrelated records untouched';

    $response{ListResourceRecordSets} = { ResourceRecordSets => [$alias, { %{$alias}, SetIdentifier => 'weighted' }] };
    @calls = ();
    App::FargateStack::Builder::remove_alias_record( $builder, $alb_arn );
    is_deeply [map { $_->[0] } @calls], [qw(DescribeLoadBalancers ListResourceRecordSets)], 'ambiguous matches untouched';

    $response{ListResourceRecordSets} = { ResourceRecordSets => [$alias] };
    $builder->{dryrun} = 1;
    @calls = ();
    App::FargateStack::Builder::remove_alias_record( $builder, $alb_arn );
    is_deeply [map { $_->[0] } @calls], [qw(DescribeLoadBalancers ListResourceRecordSets)], 'dryrun does not delete';
    $builder->{dryrun} = 0;

    @calls = ();
    App::FargateStack::Builder::remove_alias_record( $builder, undef );
    is_deeply \@calls, [], 'no ALB ARN does not delete';

    $response{DescribeLoadBalancers} = "LoadBalancerNotFound\n";
    @calls = ();
    App::FargateStack::Builder::remove_alias_record( $builder, $alb_arn );
    is_deeply [map { $_->[0] } @calls], ['DescribeLoadBalancers'], 'missing ALB does not delete';

    $response{DescribeLoadBalancers} = "AccessDenied\n";
    @calls = ();
    eval { App::FargateStack::Builder::remove_alias_record( $builder, $alb_arn ); };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'ALB lookup failure propagated';
    is_deeply [map { $_->[0] } @calls], ['DescribeLoadBalancers'], 'no delete after lookup failure';

    $response{DescribeLoadBalancers} = { LoadBalancers => [{ LoadBalancerArn => $alb_arn, DNSName => $dns_name }] };
    $response{ListResourceRecordSets} = "AccessDenied\n";
    @calls = ();
    eval { App::FargateStack::Builder::remove_alias_record( $builder, $alb_arn ); };
    like $EVAL_ERROR, qr/AccessDenied/sm, 'Route53 lookup failure propagated';
    is_deeply [map { $_->[0] } @calls], [qw(DescribeLoadBalancers ListResourceRecordSets)], 'no delete after DNS lookup failure';
  };
}

done_testing;

1;
