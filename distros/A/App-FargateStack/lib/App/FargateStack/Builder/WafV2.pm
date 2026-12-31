package App::FargateStack::Builder::WafV2;

use strict;
use warnings;

use App::WafV2;
use App::FargateStack::Builder::Utils qw(log_die);
use App::FargateStack::Constants;
use App::FargateStack::Ownership qw(resource_boolean);
use Carp;
use CLI::Simple::Constants qw(:booleans);
use Data::Dumper;
use Digest::MD5 qw(md5_hex);
use English qw(no_match_vars);
use JSON;
use List::Util qw(none min);
use Storable qw(dclone);

use Role::Tiny;

########################################################################
sub managed_rules {
########################################################################
  my ( $self, $managed_rules ) = @_;

  my @remove_list;
  my @managed_rule_list;

  foreach my $rule_set ( @{$managed_rules} ) {
    if ( $rule_set =~ /^[\-](.*)$/xsmi ) {
      push @remove_list, $1;
      next;
    }

    if ( $WAF_MANAGED_RULE_BUNDLES{$rule_set} ) {
      foreach ( @{ $WAF_MANAGED_RULE_BUNDLES{$rule_set} } ) {
        push @managed_rule_list, @{ $WAF_MANAGED_RULES{$_} };
      }
    }
    elsif ( $WAF_MANAGED_RULES{$rule_set} ) {
      push @managed_rule_list, @{ $WAF_MANAGED_RULES{$rule_set} };
    }
    else {
      log_die( $self, 'ERROR: no such managed rule: %s', $rule_set );
    }
  }

  foreach my $rule (@remove_list) {
    @managed_rule_list = grep { $rule ne $_ } @managed_rule_list;
  }

  return \@managed_rule_list;
}

########################################################################
sub create_rule_list {
########################################################################
  my ( $self, $waf_config ) = @_;

  my @rule_list;

  my $priority = 1;

  my $rule_stub = decode_json($WAF_RULE_STUB);

  if ( !$waf_config->{managed_rules} ) {
    $waf_config->{managed_rules} = [qw(default)];
  }

  my $managed_rules = $self->managed_rules( $waf_config->{managed_rules} );

  foreach my $metric_name ( @{$managed_rules} ) {
    my $rule = dclone $rule_stub;

    $rule->{Name}                                           = $metric_name;
    $rule->{Statement}->{ManagedRuleGroupStatement}->{Name} = $metric_name;
    $rule->{VisibilityConfig}->{MetricName}                 = $metric_name;
    $rule->{Priority}                                       = $priority++;

    push @rule_list, $rule;
  }

  return \@rule_list;
}

########################################################################
sub build_waf {
########################################################################
  my ($self) = @_;

  ######################################################################
  ## init
  ######################################################################
  my $config = $self->get_config;

  my $dryrun = $self->get_dryrun;

  # if no alb or no waf section skip this build (avoid autovivification)
  return
    if !exists $config->{alb};

  my $alb = $config->{alb};

  return
    if !exists $alb->{waf};

  my $waf_config = $alb->{waf};

  return
    if !resource_boolean( $waf_config, 'enabled', $FALSE );

  my $alb_arn = $alb->{arn};
  my $has_alb = $alb_arn && $alb_arn =~ m{\Aarn:[^:]+:elasticloadbalancing:[^:]+:[0-9]{12}:loadbalancer/app/}xsm;

  log_die( $self, 'ERROR: no valid ALB ARN for WAF association' )
    if !$dryrun && !$has_alb;

  $waf_config->{name} //= $self->create_default('web-acl-name');
  my $name = $waf_config->{name};

  my $rules = $self->create_rule_list($waf_config);
  my $waf   = $self->fetch_wafv2;

  my $web_acls = $waf->list_web_acls( scope => 'REGIONAL', query => 'WebACLs' );
  $waf->check_result( message => 'ERROR: could not list web acls' );

  my ($summary) = grep { $_->{Name} eq $name } @{ $web_acls // [] };

  if ($summary) {
    my $web_acl = $waf->get_web_acl( name => $name, id => $summary->{Id} );
    $waf->check_result( message => 'ERROR: could not get web-acl: [%s]', $name );

    my $needs_update = $self->check_web_acl_state(
      name       => $name,
      waf_config => $waf_config,
      web_acl    => $web_acl,
      rules      => $rules,
    );

    if ($needs_update) {
      $self->log_warn( 'waf: web-acl: [%s] has changed...will be updated...%s', $name, $dryrun );
      $self->inc_required_resources( waf => [ $web_acl->{WebACL}->{ARN} ] );

      if ( !$dryrun ) {
        my $next_lock_token = $self->update_web_acl(
          name    => $name,
          web_acl => $web_acl,
          rules   => $rules,
          waf     => $waf,
        );

        $self->save_web_acl(
          id                  => $summary->{Id},
          scope               => 'REGIONAL',
          name                => $name,
          waf_config          => $waf_config,
          waf                 => $waf,
          expected_lock_token => $next_lock_token,
        );
      }
    }
    else {
      $self->save_web_acl( name => $name, web_acl => $web_acl, waf_config => $waf_config );
      $self->log_info( 'waf: web-acl: [%s] has not changed...skipping', $name );
      $self->inc_existing_resources( waf => $web_acl->{WebACL}->{ARN} );
    }

    my $web_acl_arn = $web_acl->{WebACL}->{ARN};
    my $arns        = $waf->list_resources_for_web_acl( $web_acl_arn, 'ResourceArns' );
    $waf->check_result( message => 'ERROR: could not list resources for web acl: [%s]', $web_acl_arn );

    if ( !$has_alb || none { $_ eq $alb_arn } @{ $arns // [] } ) {
      $self->log_warn( 'waf: web-acl: [%s] will be associated with ALB: [%s]...%s', $name, $alb->{name}, $dryrun );
      $self->inc_required_resources( 'waf:association' => [ $alb->{name} ] );

      if ( !$dryrun ) {
        $self->associate_web_acl(
          web_acl_arn  => $web_acl_arn,
          resource_arn => $alb_arn,
          waf          => $waf,
          name         => $name,
        );
      }
    }
  }
  else {
    $self->log_warn( 'waf: web-acl: [%s] does not exist...will be created...%s', $name, $dryrun );
    $self->log_warn( 'waf: web-acl: [%s] will be associated with ALB: [%s]...%s', $name, $alb->{name}, $dryrun );

    $self->inc_required_resources(
      waf => [
        sub {
          my ($dryrun) = @_;
          return $dryrun ? 'arn:???' : $waf_config->{arn};
        }
      ]
    );

    $self->inc_required_resources( 'waf:association' => [ $alb->{name} ] );
    $self->log_warn( 'waf: rule list from: [%s]', join q{,}, @{ $waf_config->{managed_rules} } );
    $self->log_debug( "waf: managed rules: %s\n", join "\n", Dumper $rules );

    if ( !$dryrun ) {
      $self->create_web_acl(
        name       => $name,
        waf_config => $waf_config,
        waf        => $waf,
        rules      => $rules,
      );
    }
  }

  return $SUCCESS;
}

########################################################################
sub check_web_acl_state {
########################################################################
  my ( $self, %args ) = @_;

  my ( $name, $waf_config, $web_acl, $rules ) = @args{qw(name waf_config web_acl rules)};

  my $current = $self->calculate_md5($web_acl);
  my $desired = $self->calculate_md5( { WebACL => { Rules => $rules } } );

  return $FALSE
    if $current eq $desired;

  my $baseline = $waf_config->{md5}         // q{};
  my $version  = $waf_config->{md5_version} // 1;

  # The old checksum included rules that might have been edited manually.
  # Only the new checksum can establish a YAML-managed baseline.
  my $match = $version == 2 && $current eq $baseline;

  # A changed lock token indicates intervening AWS writes.
  $match = $match && $web_acl->{LockToken} && $web_acl->{LockToken} eq ( $waf_config->{lock_token} // q{} );

  if ( !$match ) {
    my $diff    = $self->display_diffs( $web_acl->{WebACL}->{Rules} // [], $rules );
    my $message = sprintf 'waf: [%s] has out-of-band changes or no verified baseline; use --force to overwrite with YAML rules',
      $name;

    $self->log_warn( "%s\n%s", $message, $diff // q{} );

    croak $message
      if !$self->get_dryrun && !$self->get_force;
  }

  return $TRUE;
}

########################################################################
sub create_web_acl {
########################################################################
  my ( $self, %args ) = @_;

  my ( $name, $waf_config, $waf, $rule_list ) = @args{qw(name waf_config waf rules)};

  my $web_acl_summary = $waf->create_web_acl(
    name        => $name,
    rules       => $rule_list,
    query       => 'Summary',
    scope       => 'REGIONAL',
    metric_name => $self->get_config->{app}->{name},
  );

  $waf->check_result( message => 'ERROR: unable to create web-acl: [%s]', $name );

  $self->save_web_acl(
    id                  => $web_acl_summary->{Id},
    scope               => 'REGIONAL',
    name                => $name,
    waf_config          => $waf_config,
    waf                 => $waf,
    expected_lock_token => $web_acl_summary->{LockToken},
  );

  $self->associate_web_acl(
    web_acl_arn  => $waf_config->{arn},
    resource_arn => $self->get_config->{alb}->{arn},
    name         => $name,
    waf          => $waf,
  );

  return;
}

########################################################################
sub associate_web_acl {
########################################################################
  my ( $self, %args ) = @_;

  my ( $web_acl_arn, $resource_arn, $waf, $name ) = @args{qw(web_acl_arn resource_arn waf name)};

  my $timeout = $WAF_AVAILABILITY_TIMEOUT;

  # may need to wait for WAF to become available before associating...
  $self->log_warn('waf: associating WAF with ALB...');
  while ($TRUE) {
    $waf->associate_web_acl( $web_acl_arn, $resource_arn );

    $waf->check_result(
      message => 'ERROR: could not associate web-acl: [%s] with ALB',
      params  => [$name],
      regexp  => qr/WAFUnavailableEntityException/xmsi
    );

    last
      if !$waf->get_error || $timeout <= 0;

    my $delay = min $WAF_AVAILABILITY_SLEEP_TIME, $timeout;

    $self->log_warn( 'waf: waiting for resource to become available...sleeping for %s seconds - %s until timeout',
      $delay, $timeout );

    sleep $delay;

    $timeout -= $delay;
  }

  log_die( $self, 'ERROR: unable to associate web-acl to ALB: %s', $waf->get_error )
    if $waf->get_error;

  return;
}

########################################################################
sub calculate_md5 {
########################################################################
  my ( $self, $web_acl ) = @_;

  # Priority, not array order, determines rule evaluation order.
  my $rules = dclone( $web_acl->{WebACL}->{Rules} // [] );

  foreach my $rule ( @{$rules} ) {
    my $managed = $rule->{Statement}->{ManagedRuleGroupStatement};

    next
      if !$managed;

    foreach my $key (qw(ExcludedRules RuleActionOverrides)) {
      delete $managed->{$key}
        if ref $managed->{$key} eq 'ARRAY' && !@{ $managed->{$key} };
    }
  }

  my @sorted = sort { $a->{Priority} <=> $b->{Priority} } @{$rules};

  return md5_hex( JSON->new->canonical->encode( \@sorted ) );
}

########################################################################
sub save_web_acl {
########################################################################
  my ( $self, %args ) = @_;

  my ( $id, $name, $scope, $waf_config, $waf, $web_acl, $expected_lock_token )
    = @args{qw(id name scope waf_config waf web_acl expected_lock_token)};

  if ( !$web_acl ) {
    $web_acl = $waf->get_web_acl( scope => $scope, id => $id, name => $name );
    $waf->check_result( message => 'ERROR: could not get web-acl: [%s]', $name );
  }

  my ( $actual_id, $arn ) = @{ $web_acl->{WebACL} // {} }{qw(Id ARN)};
  my $lock_token = $web_acl->{LockToken};

  croak sprintf 'ERROR: incomplete ACL state for [%s]', $name
    if !$actual_id || !$arn || !$lock_token;

  croak sprintf 'ERROR: ACL [%s] update has not propagated; run plan again before updating', $name
    if defined $expected_lock_token && $lock_token ne $expected_lock_token;

  my $json = JSON->new->pretty->canonical->encode($web_acl);

  open my $fh, '>', 'web-acl.json'
    or croak "ERROR: could not open web-acl.json for writing\n";

  print {$fh} $json
    or croak "ERROR: could not write web-acl.json\n";

  close $fh
    or croak "ERROR: could not close web-acl.json\n";

  @{$waf_config}{qw(id arn lock_token md5 md5_version)}
    = ( $actual_id, $arn, $lock_token, $self->calculate_md5($web_acl), 2 );

  return;
}

########################################################################
sub update_web_acl {
########################################################################
  my ( $self, %args ) = @_;

  my ( $name, $web_acl, $rules, $waf ) = @args{qw(name web_acl rules waf)};

  my $remote = $web_acl->{WebACL};

  my $result = $waf->update_web_acl(
    scope             => 'REGIONAL',
    name              => $name,
    visibility_config => $remote->{VisibilityConfig},
    rules             => $rules,
    lock_token        => $web_acl->{LockToken},
    default_action    => $remote->{DefaultAction},
    description       => $remote->{Description} // q{},
    id                => $remote->{Id},
    web_acl           => $remote,
  );

  $waf->check_result( message => 'ERROR: could not update web-acl: [%s]', $name );

  croak sprintf 'ERROR: no next lock token returned for web ACL [%s]', $name
    if !$result->{NextLockToken};

  return $result->{NextLockToken};
}

1;
