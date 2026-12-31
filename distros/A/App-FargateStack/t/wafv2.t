#!/usr/bin/env perl

use strict;
use warnings;

use App::WafV2;
use App::FargateStack::Builder::WafV2;
use English qw(-no_match_vars);
use File::Temp qw(tempfile);
use JSON;
use Test::More;

my $acl_name = 'example-acl';
my $acl_arn  = 'arn:aws:wafv2:us-east-1:123456789012:regional/webacl/example-acl/acl-id';
my $alb_arn  = 'arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/example/id';
my $summary  = { Name => $acl_name, Id => 'acl-id', ARN => $acl_arn, LockToken => 'lock-token' };
my $other    = { Name => 'other-example-acl', Id => 'other-id' };

my $visibility = {
  SampledRequestsEnabled   => JSON::true,
  CloudWatchMetricsEnabled => JSON::false,
  MetricName               => 'example',
};

my $rules = [{
  Name             => 'example-rule',
  Priority         => 1,
  Statement        => { ManagedRuleGroupStatement => { VendorName => 'AWS', Name => 'AWSManagedRulesCommonRuleSet' } },
  OverrideAction   => { None => {} },
  VisibilityConfig => $visibility,
}];

my $web_acl = {
  WebACL => {
    Name             => $acl_name,
    Id               => 'acl-id',
    ARN              => $acl_arn,
    Rules            => $rules,
    DefaultAction    => { Block => {} },
    VisibilityConfig => $visibility,
    Description      => 'Example ACL',
  },
  LockToken => 'lock-token',
};

my $regex = { RegexPatternSet => { RegularExpressionList => [{ RegexString => 'old' }] }, LockToken => 'regex-lock' };
my ( @calls, @clients, @credentials );
my %response = (
  ListWebACLs            => { WebACLs => [$other, $summary] },
  GetWebACL              => $web_acl,
  CreateWebACL           => { Summary => $summary },
  UpdateWebACL           => { NextLockToken => 'new-lock' },
  AssociateWebACL        => {},
  ListResourcesForWebACL => { ResourceArns => [$alb_arn] },
  ListRegexPatternSets   => { RegexPatternSets => [{ Name => 'example.pattern' }, { Name => 'exampleXpattern' }] },
  GetRegexPatternSet     => $regex,
  UpdateRegexPatternSet  => { NextLockToken => 'new-regex-lock' },
);

########################################################################
sub respond {
########################################################################
  my ( $operation, $params ) = @_;

  push @calls, [ $operation, $params ];

  my $result = $response{$operation};

  return $result->($params)
    if ref $result eq 'CODE';

  die $result
    if !ref $result;

  return $result;
}

{
  package Local::Builder;

  use Role::Tiny::With;
  with 'App::FargateStack::Builder::WafV2';

  sub new {
    my ( $class, $waf ) = @_;

    return bless {
      waf => $waf,
      config => {
        app => { name => 'example' },
        alb => { arn => $alb_arn, name => 'example', waf => { enabled => 1, name => $acl_name } },
      },
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_dryrun { return 0; }
  sub fetch_wafv2 { return shift->{waf}; }
  sub create_rule_list { return $rules; }
  sub save_web_acl { return; }
  sub check_web_acl_state { return 0; }
  sub log_info { return; }
  sub log_warn { return; }
  sub inc_existing_resources { return; }
}

{
  no warnings qw(redefine once);

  local *Amazon::Credentials::new = sub {
    my ( $class, %args ) = @_;

    push @credentials, \%args;

    return bless {}, $class;
  };

  local *Amazon::API::WAFV2::new = sub {
    my ( $class, %args ) = @_;

    push @clients, \%args;

    return bless {}, $class;
  };

  local *Amazon::API::WAFV2::ListWebACLs = sub { return respond( 'ListWebACLs', $_[1] ); };
  local *Amazon::API::WAFV2::GetWebACL = sub { return respond( 'GetWebACL', $_[1] ); };
  local *Amazon::API::WAFV2::CreateWebACL = sub { return respond( 'CreateWebACL', $_[1] ); };
  local *Amazon::API::WAFV2::UpdateWebACL = sub { return respond( 'UpdateWebACL', $_[1] ); };
  local *Amazon::API::WAFV2::AssociateWebACL = sub { return respond( 'AssociateWebACL', $_[1] ); };
  local *Amazon::API::WAFV2::ListResourcesForWebACL = sub { return respond( 'ListResourcesForWebACL', $_[1] ); };
  local *Amazon::API::WAFV2::ListRegexPatternSets = sub { return respond( 'ListRegexPatternSets', $_[1] ); };
  local *Amazon::API::WAFV2::GetRegexPatternSet = sub { return respond( 'GetRegexPatternSet', $_[1] ); };
  local *Amazon::API::WAFV2::UpdateRegexPatternSet = sub { return respond( 'UpdateRegexPatternSet', $_[1] ); };
  local *App::WafV2::execute = sub { die 'unexpected AWS CLI invocation'; };

  my $waf = App::WafV2->new( profile => 'sandbox', region => 'us-east-1' );

  subtest 'native ACL requests' => sub {
    is_deeply $waf->list_web_acls( query => 'WebACLs' ), [$other, $summary], 'ACL projection';
    is_deeply $calls[-1], [ ListWebACLs => { Scope => 'REGIONAL' } ], 'regional default';
    is_deeply $credentials[-1], { profile => 'sandbox', region => 'us-east-1' }, 'credential context';
    is $clients[-1]->{use_paginator}, 1, 'prefer native pagination';

    is_deeply $waf->get_web_acl( name => $acl_name, id => 'acl-id' ), $web_acl, 'ACL response';
    is_deeply $calls[-1], [ GetWebACL => { Name => $acl_name, Id => 'acl-id', Scope => 'REGIONAL' } ], 'get request';

    is_deeply $waf->create_web_acl( name => $acl_name, rules => $rules, metric_name => 'example', query => 'Summary' ),
      $summary, 'ACL creation summary';
    is_deeply $calls[-1], [ CreateWebACL => {
      Name => $acl_name, Scope => 'REGIONAL', Rules => $rules, DefaultAction => { Allow => {} },
      VisibilityConfig => { SampledRequestsEnabled => JSON::true, CloudWatchMetricsEnabled => JSON::true, MetricName => 'example' },
      Description => 'Web acl example-acl',
    } ], 'native create request with defaults';

    is $waf->update_web_acl(
      name => $acl_name, id => 'acl-id', lock_token => 'lock-token', rules => $rules,
      visibility_config => encode_json($visibility), default_action => 'Block={}', query => 'NextLockToken',
    ), 'new-lock', 'optimistic lock update';
    is_deeply $calls[-1], [ UpdateWebACL => {
      Name => $acl_name, Scope => 'REGIONAL', Rules => $rules, DefaultAction => { Block => {} },
      VisibilityConfig => $visibility, Description => 'Web acl example-acl', Id => 'acl-id', LockToken => 'lock-token',
    } ], 'native update and legacy JSON/action compatibility';

    ok $waf->create_web_acl(
      name => $acl_name, rules => $rules, visibility_config => 'SampledRequestsEnabled=true,CloudWatchMetricsEnabled=false,MetricName=example',
    ), 'legacy visibility shorthand accepted';
    is_deeply $calls[-1]->[1]->{VisibilityConfig}, $visibility, 'visibility shorthand becomes native booleans';

    ok $waf->associate_web_acl( $acl_arn, $alb_arn ), 'associate ACL';
    is_deeply $calls[-1], [ AssociateWebACL => { WebACLArn => $acl_arn, ResourceArn => $alb_arn } ], 'association request';
    is_deeply $waf->list_resources_for_web_acl( $acl_arn, 'ResourceArns' ), [$alb_arn], 'resource projection';
    is_deeply $calls[-1], [ ListResourcesForWebACL => { WebACLArn => $acl_arn } ], 'resource discovery request';
    is scalar @clients, 1, 'client reused';
  };

  subtest 'rules file' => sub {
    my ( $fh, $filename ) = tempfile( UNLINK => 1 );
    print {$fh} encode_json($rules);
    close $fh;

    ok $waf->create_web_acl( name => $acl_name, rules => $filename ), 'existing JSON file accepted';
    is_deeply $calls[-1]->[1]->{Rules}, $rules, 'file decoded to native rules';

    @calls = ();
    my $ok = eval { $waf->create_web_acl( name => $acl_name, rules => {} ); 1 };
    ok !$ok, 'invalid rules rejected';
    is scalar @calls, 0, 'no AWS call with invalid rules';
  };

  subtest 'regex pattern sets' => sub {
    is_deeply $waf->list_regex_pattern_sets( name => 'example.pattern' ), [{ Name => 'example.pattern' }], 'literal substring matching';
    is_deeply $calls[-1], [ ListRegexPatternSets => { Scope => 'REGIONAL' } ], 'native regex discovery';

    is_deeply $waf->get_regex_pattern_set( name => 'example', id => 'regex-id', scope => 'CLOUDFRONT' ),
      $regex, 'regex pattern set response';
    is_deeply $calls[-1], [ GetRegexPatternSet => { Name => 'example', Id => 'regex-id', Scope => 'CLOUDFRONT' } ], 'explicit scope';

    is $waf->update_regex_pattern_set( name => 'example', id => 'regex-id', patterns => ['new'], query => 'NextLockToken' ),
      'new-regex-lock', 'regex update';
    is_deeply $calls[-1], [ UpdateRegexPatternSet => {
      Name => 'example', Id => 'regex-id', Scope => 'REGIONAL', LockToken => 'regex-lock',
      RegularExpressionList => [{ RegexString => 'old' }, { RegexString => 'new' }],
    } ], 'existing patterns and lock token retained';

    $response{GetRegexPatternSet} = "AccessDeniedException\n";
    @calls = ();
    eval { $waf->update_regex_pattern_set( name => 'example', id => 'regex-id', patterns => ['new'] ); };
    like $EVAL_ERROR, qr/AccessDeniedException/sm, 'read failure propagates';
    is_deeply [map { $_->[0] } @calls], ['GetRegexPatternSet'], 'no update after failed read';
  };

  subtest 'marker fallback' => sub {
    $response{ListWebACLs} = sub {
      my ($params) = @_;

      return $params->{NextMarker} ? { WebACLs => [$summary] } : { WebACLs => [$other], NextMarker => 'page-two' };
    };
    @calls = ();
    is_deeply $waf->list_web_acls( query => 'WebACLs' ), [$other, $summary], 'all pages returned before projection';
    is_deeply $calls[-1], [ ListWebACLs => { Scope => 'REGIONAL', NextMarker => 'page-two' } ], 'remaining marker followed';
    is $clients[-1]->{use_paginator}, 0, 'fallback uses single-page requests';

    $response{ListRegexPatternSets} = sub {
      my ($params) = @_;

      return $params->{NextMarker}
        ? { RegexPatternSets => [{ Name => 'example.pattern' }] }
        : { RegexPatternSets => [], NextMarker => 'page-two' };
    };
    @calls = ();
    is_deeply $waf->list_regex_pattern_sets( name => 'example' ), [{ Name => 'example.pattern' }], 'empty page with marker still followed';
    is scalar @calls, 2, 'stops at final page';

    $response{ListWebACLs} = sub { return { WebACLs => [], NextMarker => 'repeated' }; };
    @calls = ();
    eval { $waf->list_web_acls; };
    like $EVAL_ERROR, qr/repeated WAF pagination marker/sm, 'repeated marker rejected';
    is scalar @calls, 2, 'no infinite marker loop';

    $response{ListWebACLs} = sub {
      my ($params) = @_;

      die "AccessDeniedException\n"
        if $params->{NextMarker};

      return { WebACLs => [$other], NextMarker => 'page-two' };
    };
    ok !defined $waf->list_web_acls, 'page failure does not return partial results';
    like $waf->get_error, qr/AccessDeniedException/sm, 'page error retained';
  };

  subtest 'builder native ACL discovery and updates' => sub {
    my $builder = Local::Builder->new($waf);
    $response{ListWebACLs} = { WebACLs => [$other, $summary] };
    @calls = ();

    is $builder->build_waf, 0, 'existing ACL build';
    is_deeply $calls[1], [ GetWebACL => { Scope => 'REGIONAL', Name => $acl_name, Id => 'acl-id' } ], 'builder selects exact ACL name';

    @calls = ();
    $web_acl->{WebACL}->{TokenDomains} = ['example.com'];
    $builder->update_web_acl( name => $acl_name, web_acl => $web_acl, rules => $rules, waf => $waf );
    is_deeply $calls[-1]->[1]->{Rules}, $rules, 'builder sends native rules';
    is_deeply $calls[-1]->[1]->{DefaultAction}, { Block => {} }, 'builder sends native default action';
    is_deeply $calls[-1]->[1]->{VisibilityConfig}, $visibility, 'builder sends native visibility configuration';
    is $calls[-1]->[1]->{LockToken}, 'lock-token', 'builder retains lock token';
    is_deeply $calls[-1]->[1]->{TokenDomains}, ['example.com'], 'unmanaged mutable setting preserved';
  };
}

done_testing;

1;
