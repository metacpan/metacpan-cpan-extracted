package App::FargateStack::Builder;

use strict;
use warnings;

use App::FargateStack::Constants;
use App::S3Api;
use App::FargateStack::Ownership qw(owner_tag has_owner_tag retain_resource certificate_arn arn_in_scope);
use App::FargateStack::Builder::Utils qw(log_die confirm backend_ingress_ports);

use CLI::Simple::Constants qw(:booleans);
use Carp;
use Data::Dumper;
use Digest::MD5 qw(md5_hex);
use English qw(-no_match_vars);
use File::Basename qw(dirname);
use File::Temp qw(tempfile);
use JSON qw(decode_json);
use List::Util qw(pairs any none uniq);
use Scalar::Util qw(reftype);
use Text::ASCIITable::EasyTable;
use YAML qw(DumpFile);
use Term::ANSIColor;

use Role::Tiny;

# Localized for the duration of a teardown command, never persisted.
our $TEARDOWN_REPORT;

########################################################################
sub _teardown_record {
########################################################################
  my ( $resource, $identifier, $status, $reason ) = @_;

  return
    if !$TEARDOWN_REPORT || !defined $identifier || !length $identifier;

  $TEARDOWN_REPORT->{$resource}->{$identifier} = {
    Resource   => $resource,
    Identifier => $identifier,
    Status     => $status,
    Reason     => $reason,
  };

  return;
}

########################################################################
sub _teardown_result {
########################################################################
  my ( $resource, $identifier, $dryrun, $deleted ) = @_;

  return _teardown_record( $resource, $identifier, 'Proposed', 'Deletion planned; subject to AWS checks' )
    if $dryrun;

  return _teardown_record( $resource, $identifier, 'Removed', 'Deletion request accepted' )
    if $deleted;

  return _teardown_record( $resource, $identifier, 'Absent', 'Already absent' );
}

########################################################################
sub _teardown_inventory {
########################################################################
  my ( $self, $selected ) = @_;

  my $config = $self->get_config;
  my $tasks  = $config->{tasks};
  my $scope  = defined $selected ? 'Retained'                           : 'Remaining';
  my $reason = defined $selected ? 'Shared stack resource; use destroy' : 'Deletion not confirmed';

  _teardown_record( 'ECS cluster', ( $config->{cluster} // {} )->{name}, $scope, $reason );

  my $logs     = $config->{log_group} // {};
  my $log_name = $logs->{name}        // ( split /:/xsm, $logs->{arn} // q{} )[-1];
  _teardown_record( 'Log group', $log_name, $scope, $reason );

  foreach my $key (qw(role task_role events_role)) {
    my $role = $config->{$key} // {};
    my $name = $role->{name}   // $role->{arn};
    _teardown_record( 'IAM role',          $name,                                                  $scope, $reason );
    _teardown_record( 'IAM inline policy', sprintf( '%s/%s', $name // q{}, $role->{policy_name} ), $scope, $reason )
      if $role->{policy_name};
  }

  my $groups = $config->{security_groups} // {};
  _teardown_record( 'Task security group', ( $groups->{fargate} // {} )->{group_id}, $scope, $reason );

  foreach my $id ( keys %{ ( $groups->{fargate} // {} )->{efs_ingress} // {} } ) {
    _teardown_record( 'EFS filesystem', $id, 'Retained', 'Not deleted by teardown' );
  }

  my $bucket        = $config->{bucket} // {};
  my $retain_bucket = retain_resource( $bucket, $TRUE );

  _teardown_record(
    'S3 bucket',
    $bucket->{name} // $bucket->{arn},
    $retain_bucket ? 'Retained'          : $scope,
    $retain_bucket ? 'Retention enabled' : $reason
  );

  my $queue        = $config->{queue} // {};
  my $dlq          = $config->{dlq}   // {};
  my $retain       = retain_resource( $queue, $TRUE );
  my $queue_status = $retain ? 'Retained'          : $scope;
  my $queue_reason = $retain ? 'Retention enabled' : $reason;
  my $dlq_name     = $dlq->{name};
  $dlq_name //= sprintf '%s-dlq', $queue->{name}
    if $queue->{name} && exists $queue->{max_receive_count};

  _teardown_record( 'SQS queue',             $queue->{name} // $queue->{arn}, $queue_status, $queue_reason );
  _teardown_record( 'SQS dead-letter queue', $dlq_name      // $dlq->{arn},   $queue_status, $queue_reason );

  my $alb = $config->{alb} // {};
  my $waf = $alb->{waf}    // {};
  _teardown_record( 'WAF web ACL', $waf->{name} // $waf->{arn}, 'Retained', 'Not deleted by teardown' );

  my $http = 0;

  my @names = sort keys %{$tasks};
  if ( defined $selected && exists $tasks->{$selected} ) {
    @names = grep { $_ ne $selected } @names;
    push @names, $selected;
  }

  foreach my $name (@names) {
    my $task     = $tasks->{$name};
    my $type     = $task->{type};
    my $included = !defined $selected || $selected eq $name;
    my $status   = $included ? 'Remaining'              : 'Retained';
    my $why      = $included ? 'Deletion not confirmed' : 'Other workload not selected';

    _teardown_record( 'Task definition family', $task->{family} // $name, $status, $why );

    if ( defined $task->{schedule} ) {
      my $bus    = $task->{event_bus_name} // 'default';
      my $rule   = $self->create_default( 'rule-name', $name );
      my $target = $self->create_default( 'rule-id',   $name );
      _teardown_record( 'EventBridge rule',   "$bus/$rule",         $status, $why );
      _teardown_record( 'EventBridge target', "$bus/$rule/$target", $status, $why );
    }

    _teardown_record( 'ECS service', $name, $status, $why )
      if $type =~ /\A(?:daemon|https?)\z/xsm;

    if ( $type =~ /\Ahttps?\z/xsm ) {
      $http = 1 if $included;
      _teardown_record( 'DNS alias',       $config->{domain},                 $status, $why );
      _teardown_record( 'Target group',    $task->{target_group_arn},         $status, $why );
      _teardown_record( 'ACM certificate', certificate_arn( $config, $task ), $status, $why );
    }

    _teardown_record( 'EFS filesystem', ( $task->{efs} // {} )->{id}, 'Retained', 'Not deleted by teardown' );
  }

  if ( my $efs = $config->{efs} ) {
    my $retain = retain_resource( $efs, $TRUE );
    _teardown_record(
      'EFS filesystem',
      $efs->{id} // $efs->{name},
      $retain ? 'Retained'          : $scope,
      $retain ? 'Retention enabled' : $reason
    );
  }

  my $http_status = $http ? 'Remaining'              : 'Retained';
  my $http_reason = $http ? 'Deletion not confirmed' : 'No HTTP workload selected for deletion';

  _teardown_record( 'ALB',                $alb->{arn},                          $http_status, $http_reason );
  _teardown_record( 'ALB security group', ( $groups->{alb} // {} )->{group_id}, $http_status, $http_reason );

  _teardown_record( 'ACM certificate', certificate_arn( $config, {} ), $http_status, $http_reason )
    if !$http;

  return;
}

########################################################################
sub _show_teardown_report {
########################################################################
  my ($self) = @_;

  my @rows = map { values %{ $TEARDOWN_REPORT->{$_} } } keys %{$TEARDOWN_REPORT};

  $self->log_info('Teardown summary (configured or observed resources; not a live inventory)');

  foreach my $group (
    [ $self->get_dryrun ? 'Already Absent Resources (dryrun)' : 'Removed or Already Absent Resources', qw(Removed Absent) ],
    [ 'Proposed Removals (dryrun)',                                                                    'Proposed' ],
    [ 'Retained Resources',                                                                            'Retained' ],
    [ 'Remaining Resources (not confirmed)',                                                           'Remaining' ],
  ) {
    my ( $title, @statuses ) = @{$group};
    my @data = sort { $a->{Resource} cmp $b->{Resource} || $a->{Identifier} cmp $b->{Identifier} }
      grep {
      my $row = $_;
      any { $_ eq $row->{Status} } @statuses
      } @rows;

    next if !@data;

    my $table = easy_table(
      columns       => [qw(Resource Identifier Status Reason)],
      data          => \@data,
      table_options => { headingText => $title },
    );

    if ( $title =~ /\ARemaining/xsm ) {
      $self->log_warn("\n$table");
    }
    else {
      $self->log_info("\n$table");
    }
  }

  return;
}

########################################################################
sub _report_teardown {
########################################################################
  my ( $self, $selected, $action ) = @_;

  local $TEARDOWN_REPORT = {};

  my $inventoried = eval { $self->_teardown_inventory($selected); $TRUE; };
  if ( !$inventoried ) {
    $self->log_warn( 'ERROR: teardown report inventory incomplete: %s', $EVAL_ERROR );
  }

  my $ok    = eval { $action->(); $TRUE; };
  my $error = $EVAL_ERROR;

  # A reporting failure must not mask the original teardown exception.
  my $reported = eval { $self->_show_teardown_report; $TRUE; };
  $self->log_warn( 'ERROR: could not render teardown report: %s', $EVAL_ERROR )
    if !$reported;

  die $error
    if !$ok;

  return $SUCCESS;
}

########################################################################
sub build {
########################################################################
  my ($self) = @_;

  my ( $config, $dryrun, $tasks ) = $self->common_args(qw(config dryrun tasks));

  croak 'ERROR: bucket.policy is no longer supported; configure bucket access through the task IAM role'
    if $config->{bucket} && $config->{bucket}->{policy};

  $self->check_elb_names
    if $self->get_http;

  my $domain = $config->{domain};

  my $subnets = $self->get_subnets();

  $self->section_break;

  if ( !$self->get_force && !$dryrun ) {
    if ( !confirm('You are about to apply changes and possibly create or update resources. Proceed?') ) {
      $self->log_die('Aborting...');
    }
  }

  # Do not include the time spent waiting for confirmation.
  $self->benchmark;

  $self->log_info( 'Beginning %s phase...', $dryrun ? 'plan' : 'apply' );
  $self->section_break;

  # -- before creating any resources --
  $self->check_name_conflicts;

  $self->check_domain_conflict
    if $self->get_http;

  # -- log groups --
  $self->build_log_group;
  $self->benchmark('log-groups');
  $self->section_break;

  # -- EFS --
  if ( $config->{efs} ) {
    $self->build_efs;
    $self->benchmark('efs');
    $self->section_break;
  }

  # -- task definitions --
  $self->create_taskdef_files;
  $self->section_break;

  # -- certificate --
  if ( $domain && $self->has_https_service ) {
    $self->build_certificate( $self->has_https_service );
    $self->benchmark('certificate');
    $self->section_break;
  }

  # -- queue --
  if ( $config->{queue} && $config->{queue}->{name} ) {
    $self->build_queue;
    $self->benchmark('queue');
    $self->section_break;
  }

  # -- bucket --
  if ( $config->{bucket} && $config->{bucket}->{name} ) {
    $self->build_bucket;
    $self->benchmark('bucket');
    $self->section_break;
  }

  ## -- iam --
  $self->build_iam_role;
  $self->benchmark('iam');
  $self->section_break;

  ## -- cluster --
  $self->build_fargate_cluster;
  $self->benchmark('cluster');
  $self->section_break;

  ## -- security group --
  $self->build_security_group;
  $self->benchmark('security-group');
  $self->section_break;

  # -- task definitions --
  foreach my $task_name ( keys %{$tasks} ) {
    $self->register_task_definition($task_name);
    $self->benchmark( 'register-task-definition:' . $task_name );
    $self->section_break;
  }

  # -- EFS ingress
  if ( $config->{efs} ) {
    if ($dryrun) {
      $self->log_info('efs: task security group ingress will be authorized for the managed filesystem');
    }
    else {
      my $group = $self->find_efs_group;

      croak 'ERROR: missing managed EFS security group'
        if !$group;

      $self->authorize_efs_ingress( $config->{security_groups}->{fargate}->{group_id},
        { id => $config->{efs}->{id}, security_groups => [$group] } );
    }
  }

  foreach my $task_name ( keys %{$tasks} ) {
    next if !exists $tasks->{$task_name}->{efs} || !$tasks->{$task_name}->{efs}->{authorize_ingress};
    my $efs_config = $tasks->{$task_name}->{efs};

    # Stack-managed mounts are authorized once above.
    next if $config->{efs} && !$efs_config->{id};

    $self->authorize_efs_ingress( $config->{security_groups}->{fargate}->{group_id}, $efs_config );

    $self->benchmark('efs-ingress');
    $self->section_break;
  }

  ## -- events --
  if ( $self->has_events ) {
    $self->build_events;
    $self->benchmark('events');
    $self->section_break;
  }

  ## -- http service --
  if ( $self->get_http() ) {
    $self->build_http_service;
    $self->benchmark('http-service');
    $self->section_break;
  }

  ## -- autoscaling
  $self->build_autoscaling();
  $self->benchmark('autoscaling');
  $self->section_break;

  # -- route53 (create alias)
  if ( $self->get_http ) {
    $self->create_alias();
    $self->benchmark('route53');
    $self->section_break;
  }

  # -- WAF
  if ( $self->get_http() ) {
    $self->build_waf();
    $self->benchmark('waf');
  }

  # -- finished --
  $self->log_info( 'builder: build completed in %ds', $self->benchmark('elapsed_time') );

  my $count = count_resources( $self->get_required_resources );

  $self->log_info(
    'builder: %d %s created or updated',
    $count, join q{ },
    $count == 1 ? 'resource' : 'resources',
    $dryrun ? 'will be' : $count == 1 ? 'was' : 'were'
  );

  $self->log_info( 'builder: %d resources already exist', count_resources( $self->get_existing_resources ) );

  $self->section_break;

  ## -- benchmarks --
  my @benchmarks;
  foreach my $p ( pairs $self->dump_benchmarks() ) {
    push @benchmarks, { Resource => $p->[0], Time => $p->[1] };
  }

  my $table = easy_table(
    columns       => [qw(Resource Time)],
    data          => \@benchmarks,
    table_options => { headingText => 'Benchmarks' },
  );

  $self->log_debug("\n$table");

  # -- resources --
  foreach my $p ( pairs Required => $self->get_required_resources, Existing => $self->get_existing_resources ) {

    my $data      = [];
    my $resources = $p->[1];

    foreach my $k ( sort keys %{$resources} ) {
      my $value = resolve_resource_value( $resources->{$k} // $EMPTY, $self->get_dryrun );
      $value = sprintf '%s', join( "\n", @{$value} ) // $EMPTY;

      push @{$data}, { Resource => $k, Value => $value };
    }

    if ( @{$data} ) {
      my $table = easy_table(
        columns       => [qw(Resource Value)],
        data          => $data,
        table_options => { headingText => $p->[0] . ' Resources' }
      );

      my $level = $p->[0] eq 'Required' ? 'warn' : 'info';

      $self->get_logger->$level("\n$table");
    }
    else {
      $self->log_warn( 'builder: no %s resources', lc $p->[0] );
    }
  }

  $self->update_config;

  return $SUCCESS;
}

########################################################################
sub count_resources {
########################################################################
  my ($resources) = @_;

  my $count = 0;

  foreach my $value ( values %{ $resources // {} } ) {
    $count += ref $value && reftype($value) eq 'ARRAY' ? scalar @{$value} : 1;
  }

  return $count;
}

# resolves the resource value from the hash of resources
# TBD: better documentation of this method
########################################################################
sub resolve_resource_value {
########################################################################
  my ( $value, $dryrun ) = @_;

  return [$value]
    if !ref $value;

  if ( reftype($value) eq 'ARRAY' ) {
    my @values;

    foreach my $v ( @{$value} ) {
      if ( ref $v && reftype($v) eq 'CODE' ) {
        push @values, $v->($dryrun);
      }
      else {
        push @values, $v;
      }
    }
    return \@values;
  }
  else {
    return [ $value->($dryrun) ];
  }
}

########################################################################
sub get_scheduled_action_names {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  my @scheduled_action_names;

  foreach ( keys %{ $config->{tasks} } ) {
    next if !exists $config->{tasks}->{$_}->{autoscaling};
    next if !exists $config->{tasks}->{$_}->{autoscaling}->{scheduled};
    push @scheduled_action_names, keys %{ $config->{tasks}->{$_}->{autoscaling}->{scheduled} };
  }

  return @scheduled_action_names;
}

########################################################################
sub update_config_id {
########################################################################
  my ($self) = @_;

  $Data::Dumper::Sortkeys = $TRUE;

  my $config = $self->get_config;

  delete $config->{id};
  delete $config->{last_updated};

  my $md5_hex = md5_hex( Dumper( $self->get_config ) );

  $config->{id} = $md5_hex;

  $config->{last_updated} = scalar localtime;

  return $config;
}

########################################################################
sub update_config {
########################################################################
  my ($self) = @_;

  $self->log_warn( 'builder: config file %s %s be updated', $self->get_config_name, $self->get_update ? 'will' : 'will not' );

  return
    if !$self->get_update;

  $self->save_config_file( $self->get_config_name, $self->update_config_id );

  return;
}

########################################################################
sub save_config_file {
########################################################################
  my ( $self, $config_name, $config ) = @_;

  # rename() cannot cross filesystems, so write beside the original.
  my ( $fh, $filename ) = tempfile( 'fargate-stack-XXXX', SUFFIX => '.yml', DIR => dirname($config_name) );
  close $fh;

  my $backup = "${config_name}.bak";

  my $saved = eval {
    DumpFile( $filename, $config );

    croak sprintf 'ERROR: could not back up [%s]: %s', $config_name, $OS_ERROR
      if -e $config_name && !rename $config_name, $backup;

    if ( !rename $filename, $config_name ) {
      my $error = $OS_ERROR;

      # Do not leave the stack without a configuration file.
      rename $backup, $config_name
        if !-e $config_name;

      croak sprintf 'ERROR: could not replace [%s]: %s', $config_name, $error;
    }

    return $TRUE;
  };

  if ( !$saved ) {
    my $error = $EVAL_ERROR;
    unlink $filename;
    die $error;
  }

  return $TRUE;
}

########################################################################
sub configure_alb {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;

  my $is_secure = $self->has_https_service;

  # default ALB type is private with a listener on port 80
  my $alb_config = $config->{alb} // {};
  $alb_config->{type} //= $is_secure ? 'public' : 'private';
  $alb_config->{port} //= $is_secure ? '443'    : '80';

  croak "invalid alb type, must be 'public' or 'private'\n"
    if $alb_config->{type} !~ /\A(?:public|private)\z/xsm;

  $alb_config->{redirect_80} //= $TRUE
    if $is_secure;

  $self->log_warn('WARNING: public HTTP service exposes unencrypted traffic; consider HTTPS')
    if !$is_secure && $alb_config->{type} eq 'public';

  $config->{alb} = $alb_config;

  # Earlier versions saved redirect_80 in the wrong section.
  if ( ref $config->{arn} eq 'HASH' ) {
    delete $config->{arn}->{redirect_80};

    delete $config->{arn}
      if !%{ $config->{arn} };
  }

  return;
}

########################################################################
sub _rule_targets {
########################################################################
  my ($rule) = @_;

  my @targets;
  foreach my $action ( @{ $rule->{Actions} // [] } ) {
    push @targets, $action->{TargetGroupArn}
      if $action->{TargetGroupArn};

    push @targets, map { $_->{TargetGroupArn} // () } @{ ( $action->{ForwardConfig} // {} )->{TargetGroups} // [] };
  }

  return uniq @targets;
}

########################################################################
sub _rule_matches_domain {
########################################################################
  my ( $rule, $domain ) = @_;

  my $conditions = $rule->{Conditions} // [];

  return
    if @{$conditions} != 1 || ( $conditions->[0]->{Field} // q{} ) ne 'host-header';

  my $values = ( $conditions->[0]->{HostHeaderConfig} // {} )->{Values} // $conditions->[0]->{Values} // [];

  return @{$values} == 1 && $values->[0] eq $domain;
}

########################################################################
sub alb_is_shared {
########################################################################
  my ( $self, $arn, $target ) = @_;

  my $elb    = $self->fetch_elbv2;
  my $config = $self->get_config;
  my $domain = $config->{domain};
  my $port   = $config->{alb}->{port};

  my $groups = $elb->describe_target_groups( $arn, 'TargetGroups' );
  $elb->check_result( message => 'ERROR: could not describe target groups for [%s]', $arn );

  croak 'ERROR: no target group inventory returned'
    if ref($groups) ne 'ARRAY';

  return $TRUE
    if any { ( $_->{TargetGroupArn} // q{} ) ne $target } @{ $groups // [] };

  my $listeners = $elb->describe_listeners( $arn, 'Listeners' );
  $elb->check_result( message => 'ERROR: could not describe listeners for [%s]', $arn );

  croak 'ERROR: no listener inventory returned'
    if ref($listeners) ne 'ARRAY';

  foreach my $listener ( @{ $listeners // [] } ) {
    if ( $port && $listener->{Port} && $listener->{Port} != $port ) {
      return $TRUE
        if $listener->{Port} != 80 || !$config->{alb}->{redirect_80};
    }

    my $rules = $elb->describe_rules( $listener->{ListenerArn}, 'Rules' );
    $elb->check_result( message => 'ERROR: could not describe rules for [%s]', $listener->{ListenerArn} );

    croak 'ERROR: no listener rule inventory returned'
      if ref($rules) ne 'ARRAY';

    foreach my $rule ( @{ $rules // [] } ) {
      my @targets = _rule_targets($rule);

      return $TRUE
        if any { $_ ne $target } @targets;

      next
        if $rule->{IsDefault};

      return $TRUE
        if !_rule_matches_domain( $rule, $domain );
    }
  }

  return $FALSE;
}

########################################################################
sub remove_listener_rules {
########################################################################
  my ( $self, $alb_arn, $target ) = @_;

  my ( $config, $dryrun ) = $self->common_args(qw(config dryrun));

  my $elb    = $self->fetch_elbv2;
  my $domain = $config->{domain};

  my $listeners = $elb->describe_listeners( $alb_arn, 'Listeners' );
  $elb->check_result( message => 'ERROR: could not describe listeners for [%s]', $alb_arn );

  croak 'ERROR: no listener inventory returned'
    if ref($listeners) ne 'ARRAY';

  foreach my $listener ( @{ $listeners // [] } ) {
    my $rules = $elb->describe_rules( $listener->{ListenerArn}, 'Rules' );
    $elb->check_result( message => 'ERROR: could not describe rules for [%s]', $listener->{ListenerArn} );

    croak 'ERROR: no listener rule inventory returned'
      if ref($rules) ne 'ARRAY';

    foreach my $rule ( @{ $rules // [] } ) {
      my @targets = _rule_targets($rule);

      if ( $rule->{IsDefault} ) {
        next
          if !$target || !any { $_ eq $target } @targets;

        croak 'ERROR: target group is part of a shared default action; remove the reference before teardown'
          if @targets != 1 || @{ $rule->{Actions} // [] } != 1 || ( $rule->{Actions}->[0]->{Type} // q{} ) ne 'forward';

        $self->log_warn( 'elbv2: replacing default forward to [%s] with fixed 404...%s', $target, $dryrun );

        if ( !$dryrun ) {
          $elb->modify_listener_actions(
            $listener->{ListenerArn},
            [ { Type => 'fixed-response', FixedResponseConfig => { StatusCode => '404' } } ],
          );
          $elb->check_result( message => 'ERROR: could not reset listener [%s]', $listener->{ListenerArn} );
        }

        next;
      }

      if ( !_rule_matches_domain( $rule, $domain ) || any { $_ ne $target } @targets ) {
        croak 'ERROR: target group is referenced by another listener rule; remove the reference before teardown'
          if $target && any { $_ eq $target } @targets;

        next;
      }

      # Remove only this domain's forwarding or redirect rule.
      next
        if !@targets && ( @{ $rule->{Actions} // [] } != 1 || ( $rule->{Actions}->[0]->{Type} // q{} ) ne 'redirect' );

      _teardown_record( 'ALB listener rule', $rule->{RuleArn}, 'Remaining', 'Deletion not confirmed' );
      $self->log_warn( 'elbv2: listener rule [%s] will be deleted...%s', $rule->{RuleArn}, $dryrun );

      if ( !$dryrun ) {
        $elb->delete_rule( $rule->{RuleArn} );
        my $deleted = $elb->check_result( message => 'ERROR: could not delete rule [%s]', $rule->{RuleArn} );
        _teardown_result( 'ALB listener rule', $rule->{RuleArn}, $dryrun, $deleted );
      }
      else {
        _teardown_result( 'ALB listener rule', $rule->{RuleArn}, $dryrun );
      }
    }
  }

  return;
}

=pod

For multi-task configuration files we cannot delete these resources:

 - role, policy
 - log group
 - Fargate security group
 - cluster

For http services we can delete

 - ALB if it is was provisioned by App::FargateStack
 - ALB security group
 - Alias record
 - target group

For scheduled task we can delete

 - rule 
 - rule target

Shared stack resources are removed only by C<destroy_stack>.

=cut

########################################################################
sub _teardown_cluster {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  my $name   = ( $config->{cluster} // {} )->{name} // $self->create_default('cluster-name');
  my $ecs    = $self->fetch_ecs;
  my $result = $ecs->describe_clusters($name);

  my $found = $ecs->check_result(
    message => 'ERROR: could not describe cluster: [%s]',
    params  => [$name],
    regexp  => qr/ClusterNotFoundException/xsm,
  );

  return
    if !$found;

  croak sprintf 'ERROR: missing cluster details for [%s]', $name
    if !$result || !defined $result->{clusters};

  croak sprintf 'ERROR: could not establish cluster state for [%s]', $name
    if any { ( $_->{reason} // q{} ) ne 'MISSING' } @{ $result->{failures} // [] };

  my ($cluster) = grep { $_->{clusterName} eq $name && $_->{status} ne 'INACTIVE' } @{ $result->{clusters} };

  croak sprintf 'ERROR: cluster [%s] is not ACTIVE', $name
    if $cluster && $cluster->{status} ne 'ACTIVE';

  return $cluster;
}

########################################################################
sub _teardown_rule {
########################################################################
  my ( $self, $task_name ) = @_;

  my $task   = $self->get_config->{tasks}->{$task_name};
  my $events = $self->fetch_events;
  $events->set_event_bus_name( $task->{event_bus_name} // 'default' );

  my $name  = $self->create_default( 'rule-name', $task_name );
  my $rule  = $events->describe_rule($name);
  my $found = $events->check_result(
    message => 'ERROR: could not describe rule: [%s]',
    params  => [$name],
    regexp  => qr/ResourceNotFoundException/xsm,
  );

  return
    if !$found;

  # The state of a rule of another stack is not relevant to this one.
  return
    if $self->rule_cluster_conflict($task_name);

  croak sprintf 'ERROR: no rule state for [%s]', $name
    if !$rule || !defined $rule->{State};

  croak sprintf 'ERROR: disable scheduled task [%s] first', $task_name
    if $rule->{State} ne 'DISABLED';

  return $rule;
}

########################################################################
sub validate_teardown {
########################################################################
  my ( $self, $task_name ) = @_;

  my $tasks = $self->get_config->{tasks};
  my @names = defined $task_name ? ($task_name) : sort keys %{$tasks};

  foreach my $name (@names) {
    croak sprintf 'ERROR: unknown task [%s]', $name
      if !exists $tasks->{$name};

    $self->_teardown_rule($name)
      if defined $tasks->{$name}->{schedule};
  }

  my $cluster = $self->_teardown_cluster;

  return
    if !$cluster;

  my $cluster_name = $cluster->{clusterName};
  my $ecs          = $self->fetch_ecs;
  my $services     = $ecs->list_services( $cluster_name, 'serviceArns' );
  $ecs->check_result( message => 'ERROR: could not list services for [%s]', $cluster_name );

  foreach my $arn ( @{ $services // [] } ) {
    my ($name) = $arn =~ m{([^/]+)\z}xsm;

    next if defined $task_name && $name ne $task_name;

    croak sprintf 'ERROR: service [%s] is not managed by this stack', $name
      if !exists $tasks->{$name} || $tasks->{$name}->{type} !~ /\A(?:https?|daemon)\z/xsm;

    my $details = $ecs->describe_services( cluster_name => $cluster_name, service_name => $name, query => 'services' );
    $ecs->check_result( message => 'ERROR: could not describe service [%s]', $name );

    my ($service) = @{ $details // [] };

    croak sprintf 'ERROR: missing service details for [%s]', $name
      if !$service || any { !defined $service->{$_} } qw(desiredCount runningCount pendingCount);

    croak sprintf 'ERROR: service [%s] is still running...stop service first.', $name
      if any { $service->{$_} } qw(desiredCount runningCount pendingCount);
  }

  # ListTasks includes tasks whose desired state is RUNNING even when their
  # current state is PENDING. Cluster counts also cover tasks stopping.
  if ( !defined $task_name && ( $cluster->{runningTasksCount} || $cluster->{pendingTasksCount} ) ) {
    croak 'ERROR: cluster still has running or pending tasks';
  }

  my $arns = $ecs->list_tasks( $cluster_name, 'taskArns', 'RUNNING' );
  $ecs->check_result( message => 'ERROR: could not list tasks for [%s]', $cluster_name );

  if ( !defined $task_name ) {
    croak 'ERROR: cluster still has running or pending tasks'
      if @{ $arns // [] };
    return;
  }

  my $family = $tasks->{$task_name}->{family} // $task_name;

  # Do not block deletion of one workload because another is active.
  # Include stopping tasks if the cluster reports running or pending work.
  my @arns = @{ $arns // [] };
  if ( $cluster->{runningTasksCount} || $cluster->{pendingTasksCount} ) {
    my $stopping = $ecs->list_tasks( $cluster_name, 'taskArns', 'STOPPED' );
    $ecs->check_result( message => 'ERROR: could not list stopped tasks for [%s]', $cluster_name );
    @arns = uniq @arns, @{ $stopping // [] };
  }

  while ( my @batch = splice @arns, 0, 100 ) {
    my $details = $ecs->describe_tasks( $cluster_name, \@batch, 'tasks' );
    $ecs->check_result( message => 'ERROR: could not describe tasks for [%s]', $cluster_name );

    croak 'ERROR: incomplete task details during teardown'
      if scalar @{ $details // [] } != scalar @batch;

    foreach my $task ( @{$details} ) {
      next if ( $task->{lastStatus} // q{} ) eq 'STOPPED';

      croak 'ERROR: missing task definition during teardown'
        if !$task->{taskDefinitionArn};

      croak sprintf 'ERROR: task [%s] is still running or pending', $task_name
        if $task->{taskDefinitionArn} =~ m{/\Q$family\E:\d+\z}xsm;
    }
  }

  return;
}

########################################################################
sub confirm_teardown {
########################################################################
  my ( $prompt, @args ) = @_;

  croak 'Teardown aborted; remaining resources were not deleted'
    if !confirm( $prompt, @args );

  return $TRUE;
}

########################################################################
sub destroy_stack {
########################################################################
  my ($self) = @_;

  return $self->_report_teardown( undef, sub { return $self->_destroy_stack; } );
}

########################################################################
sub _destroy_stack {
########################################################################
  my ($self) = @_;

  my ( $tasks, $dryrun ) = $self->common_args(qw(tasks dryrun));

  retain_resource( $self->get_config->{bucket} // {}, $TRUE );
  retain_resource( $self->get_config->{efs}    // {}, $TRUE );

  $self->validate_teardown;

  foreach my $name ( sort keys %{$tasks} ) {
    $self->delete_task_resources( $name, $TRUE );
  }

  my $confirm_all = $self->get_confirm_all && !$self->get_force;

  $self->_run_teardown(
    sub {
      $self->_delete_log_group($confirm_all);
      $self->_delete_roles($confirm_all);
      $self->_delete_security_group($confirm_all);
      $self->_delete_cluster($confirm_all);
      $self->_delete_queues($confirm_all);
      $self->_delete_bucket($confirm_all);
      $self->_delete_efs($confirm_all)
        if $self->get_config->{efs};

      if ( !$dryrun && $self->get_purge_config ) {
        foreach my $name ( keys %{$tasks} ) {
          $self->_purge_task_config($name);
        }
      }

      return;
    }
  );

  return $SUCCESS;
}

########################################################################
sub _purge_task_config {
########################################################################
  my ( $self, $name ) = @_;

  my $config = $self->get_config;
  my $task   = $config->{tasks}->{$name};

  # Preserve shared resource references before dropping workload metadata.
  my $arn = certificate_arn( $config, $task );
  $config->{certificate}->{arn} //= $arn
    if $arn;

  my $efs   = $task->{efs};
  my $group = ( $config->{security_groups} // {} )->{fargate};

  if ( $group && $group->{group_id} && $efs && $efs->{authorize_ingress} && $efs->{id} ) {
    $group->{efs_ingress}->{ $efs->{id} } = { %{$efs} };
  }

  delete $config->{tasks}->{$name};

  return;
}

########################################################################
sub _save_teardown {
########################################################################
  my ($self) = @_;

  my $config = $self->get_config;
  delete @{$config}{qw(id last_updated)};
  $self->update_config;

  return;
}

########################################################################
sub _run_teardown {
########################################################################
  my ( $self, $delete ) = @_;

  # Save progress even when the caller catches the deletion exception.
  my $ok    = eval { $delete->(); $TRUE; };
  my $error = $EVAL_ERROR;

  my $saved      = $self->get_dryrun || eval { $self->_save_teardown; $TRUE; };
  my $save_error = $EVAL_ERROR;

  if ( !$ok ) {
    # A failed save must not mask the original teardown exception.
    $self->log_warn( 'ERROR: could not save configuration: %s', $save_error )
      if !$saved;

    die $error;
  }

  die $save_error
    if !$saved;

  return;
}

########################################################################
sub delete_task_resources {
########################################################################
  my ( $self, $task_name, $destroy ) = @_;

  return $self->_report_teardown( $task_name, sub { return $self->_delete_workload($task_name); } )
    if !$destroy;

  return $self->_delete_workload( $task_name, $destroy );
}

########################################################################
sub _delete_workload {
########################################################################
  my ( $self, $task_name, $destroy ) = @_;

  my ( $config, $tasks, $dryrun ) = $self->common_args(qw(config tasks dryrun));
  croak sprintf 'ERROR: unknown task [%s]', $task_name
    if !exists $tasks->{$task_name};

  my $type = $tasks->{$task_name}->{type};

  if ( !$destroy ) {
    $self->validate_teardown($task_name);

    confirm_teardown( 'Are you sure you want to delete the %s (%s) task?', $task_name, $type )
      if !$self->get_force;
  }

  my $confirm_all = $self->get_confirm_all && !$self->get_force;

  $self->_run_teardown(
    sub {
      $self->_delete_scheduled_task( $confirm_all, $task_name )
        if defined $tasks->{$task_name}->{schedule};

      if ( $type =~ /\A(?:daemon|https?)\z/xsm ) {
        $self->_delete_service( $confirm_all, $task_name, $type );

        $self->_delete_alias_record($confirm_all)
          if $type ne 'daemon';
      }

      if ( $type =~ /\Ahttps?\z/xsm ) {
        $self->_delete_http( $confirm_all, $task_name );

        $self->_delete_certificate( $task_name, $confirm_all )
          if certificate_arn( $config, $tasks->{$task_name} );
      }

      $self->_delete_target_group( $confirm_all, $task_name );
      $self->_delete_task_definitions( $confirm_all, $task_name );

      $self->_purge_task_config($task_name)
        if !$dryrun && !$destroy && $self->get_purge_config;

      return;
    }
  );

  return $SUCCESS;
}

########################################################################
sub _delete_efs {
########################################################################
  my ( $self, $confirm_all ) = @_;

  my $config = $self->get_config;
  my $spec   = $config->{efs};
  my $name   = $spec->{id} // $spec->{name};
  my $dryrun = $self->get_dryrun;
  my $retain = retain_resource( $spec, $TRUE );

  confirm_teardown( 'efs: permanently delete filesystem [%s] and all its contents?', $name )
    if !$retain && $confirm_all;

  my $filesystem;
  my $verified = eval {
    $filesystem = $self->find_stack_efs;
    $TRUE;
  };

  if ( !$verified ) {
    $self->log_warn( 'efs: retaining [%s]: %s', $name, $EVAL_ERROR );
    _teardown_record( 'EFS filesystem', $name, 'Retained', 'Ownership or discovery not established' );
    return;
  }

  my $group;
  my $group_verified = eval {
    $group = $self->find_efs_group;
    $TRUE;
  };

  if ( !$group_verified ) {
    $self->log_warn( 'efs: retaining security group: %s', $EVAL_ERROR );
    _teardown_record( 'EFS security group', $self->efs_group_name, 'Retained', 'Ownership or discovery not established' );
  }

  my $id      = $filesystem ? $filesystem->{FileSystemId}   : undef;
  my $targets = $id         ? $self->stack_efs_targets($id) : [];
  my $status  = $retain     ? 'Retained'                    : 'Remaining';
  my $reason  = $retain     ? 'Retention enabled'           : 'Deletion not confirmed';

  _teardown_record( 'EFS filesystem',     $name,  $status, $reason );
  _teardown_record( 'EFS security group', $group, $status, $reason );

  foreach my $target ( @{$targets} ) {
    _teardown_record( 'EFS mount target', $target->{MountTargetId}, $status, $reason );
  }

  return
    if $retain;

  my $efs = $self->fetch_efs;
  my $ec2 = $self->get_ec2;

  if ($id) {
    $self->log_warn( 'efs: filesystem [%s] and all contents will be deleted...%s', $id, $dryrun );

    foreach my $target ( @{$targets} ) {
      my $target_id = $target->{MountTargetId};

      if ( !$dryrun && ( $target->{LifeCycleState} // q{} ) ne 'deleting' ) {
        $efs->delete_mount_target($target_id);
        $efs->check_result(
          message => 'ERROR: could not delete mount target [%s]',
          params  => [$target_id],
          regexp  => qr/MountTargetNotFound/xsm
        );
      }

      _teardown_result( 'EFS mount target', $target_id, $dryrun )
        if $dryrun;
    }

    if ( !$dryrun ) {
      $self->efs_wait(
        "removal of mount targets for $id",
        sub {
          return !@{ $self->stack_efs_targets($id) };
        }
      );

      foreach my $target ( @{$targets} ) {
        _teardown_result( 'EFS mount target', $target->{MountTargetId}, $FALSE, $TRUE );
      }

      # Recheck ownership before issuing the irreversible deletion.
      my $current = $self->find_stack_efs;

      if ($current) {
        if ( ( $current->{LifeCycleState} // q{} ) ne 'deleting' ) {
          $efs->delete_file_system($id);
          $efs->check_result(
            message => 'ERROR: could not delete filesystem [%s]',
            params  => [$id],
            regexp  => qr/FileSystemNotFound/xsm
          );
        }

        $self->efs_wait( "removal of filesystem $id", sub { return !$self->find_stack_efs; } );
      }

      _teardown_result( 'EFS filesystem', $name, $FALSE, $TRUE );
    }
    else {
      _teardown_result( 'EFS filesystem', $name, $dryrun );
    }
  }
  else {
    _teardown_result( 'EFS filesystem', $name, $FALSE, $FALSE );
  }

  delete @{$spec}{qw(id arn)}
    if !$dryrun;

  if ($group) {
    if ($dryrun) {
      _teardown_result( 'EFS security group', $group, $dryrun );
      return;
    }

    # Do not remove a group whose ownership changed during teardown.
    my $current;
    my $still_owned = eval {
      $current = $self->find_efs_group;
      $TRUE;
    };

    if ( !$still_owned || ( $current && $current ne $group ) ) {
      $self->log_warn( 'efs: retaining security group [%s]; could not reverify ownership', $group );
      _teardown_record( 'EFS security group', $group, 'Retained', 'Ownership or identity changed' );
      return;
    }

    if ($current) {
      $ec2->delete_security_group($group);
      my $deleted = $ec2->check_result(
        message => 'ERROR: could not delete EFS security group [%s]',
        params  => [$group],
        regexp  => qr/InvalidGroup.NotFound|DependencyViolation/xsm,
        warn    => $TRUE
      );

      if ( !$deleted && $ec2->get_error =~ /DependencyViolation/xsm ) {
        _teardown_record( 'EFS security group', $group, 'Remaining', 'Security group has dependencies' );
        return;
      }

      _teardown_result( 'EFS security group', $group, $FALSE, $deleted );
    }
    else {
      _teardown_result( 'EFS security group', $group, $FALSE, $FALSE );
    }
  }

  return;
}

########################################################################
sub _inspect_teardown_bucket {
########################################################################
  my ( $self, $s3 ) = @_;

  my $config = $self->get_config;
  my $name   = $config->{bucket}->{name};
  my $owner  = $config->{account};

  croak 'Stack account and region are required for bucket deletion'
    if !$owner || !$config->{region};

  my $tags = $s3->get_bucket_tagging( expected_bucket_owner => $owner );

  return $FALSE
    if !defined $tags;

  croak 'Bucket ownership not established'
    if !ref $tags || reftype($tags) ne 'HASH' || ( $tags->{CreatedBy} // q{} ) ne owner_tag($config);

  # A version listing includes current objects, old versions and delete
  # markers. We only need the first entry to establish non-emptiness.
  my $listing = $s3->list_object_versions( max_keys => 1, expected_bucket_owner => $owner );

  return $FALSE
    if !defined $listing;

  croak 'Bucket contents could not be verified'
    if !ref $listing
    || reftype($listing) ne 'HASH'
    || ( $listing->{bucket} // q{} ) ne $name
    || !defined $listing->{is_truncated}
    || $listing->{is_truncated} !~ /\A[01]\z/xsm;

  foreach my $field (qw(versions delete_markers common_prefixes)) {
    croak 'Bucket contents could not be verified'
      if !ref $listing->{$field} || reftype( $listing->{$field} ) ne 'ARRAY';
  }

  croak 'Bucket contains objects or object versions'
    if @{ $listing->{versions} };

  croak 'Bucket contains delete markers'
    if @{ $listing->{delete_markers} };

  croak 'Bucket listing is not empty or complete'
    if $listing->{is_truncated} || @{ $listing->{common_prefixes} };

  return $TRUE;
}

########################################################################
sub _delete_bucket {
########################################################################
  my ( $self, $confirm_all ) = @_;

  my $config = $self->get_config;
  my $bucket = $config->{bucket} // {};
  my $name   = $bucket->{name};

  return
    if !$name || retain_resource( $bucket, $TRUE );

  my $dryrun = $self->get_dryrun;

  confirm_teardown( 's3: delete bucket [%s] if owned and empty?', $name )
    if $confirm_all && !$dryrun;

  my ( $s3, $found );

  # Discover after confirmation so the eligibility check is fresh.
  my $verified = eval {
    $s3    = App::S3Api->new( %{ $self->get_global_options }, name => $name );
    $found = $self->_inspect_teardown_bucket($s3);

    return $TRUE;
  };

  if ( !$verified ) {
    $self->_retain_bucket( $name, $EVAL_ERROR );
    return;
  }

  if ( !$found ) {
    _teardown_result( 'S3 bucket', $name, $FALSE, $FALSE );

    delete $bucket->{arn}
      if !$dryrun;

    return;
  }

  if ($dryrun) {
    _teardown_result( 'S3 bucket', $name, $dryrun );
    return;
  }

  $self->log_warn( 's3: bucket [%s] will be deleted', $name );

  my $deleted = eval { $s3->delete_bucket( expected_bucket_owner => $config->{account} ); };

  if ( !$deleted ) {
    my $error = $EVAL_ERROR || 'Bucket deletion not confirmed';

    if ( $error =~ /\bBucketNotEmpty\b/xsm ) {
      $self->_retain_bucket( $name, 'Bucket contains objects or versions; deletion refused by S3' );
      return;
    }

    if ( $error =~ /\bNoSuchBucket\b/xsm ) {
      _teardown_result( 'S3 bucket', $name, $FALSE, $FALSE );
    }
    else {
      _teardown_record( 'S3 bucket', $name, 'Remaining', 'Deletion failed; see error' );
      die $error;
    }
  }
  else {
    _teardown_result( 'S3 bucket', $name, $FALSE, $TRUE );
  }

  delete $bucket->{arn};

  return;
}

########################################################################
sub _retain_bucket {
########################################################################
  my ( $self, $name, $error ) = @_;

  $self->log_warn( 's3: retaining bucket [%s]: %s', $name, $error );

  my ($reason) = split /\n/xsm, $error;
  $reason =~ s/\s+at\s+.*\s+line\s+\d+.*\z//xsm;

  _teardown_record( 'S3 bucket', $name, 'Retained', $reason );

  return;
}

########################################################################
sub _inspect_teardown_queue {
########################################################################
  my ( $self, $sqs, $name ) = @_;

  my $config = $self->get_config;
  my $url    = $sqs->queue_exists($name);

  return
    if !$url;

  my $attributes = $sqs->get_queue_attributes( queue_url => $url, query => 'Attributes' );
  $sqs->check_result( message => 'ERROR: could not inspect queue [%s]', params => [$name] );

  croak sprintf 'Queue [%s] attributes not verified', $name
    if !ref $attributes || reftype($attributes) ne 'HASH';

  my $arn      = $attributes->{QueueArn};
  my $expected = sprintf $QUEUE_ARN_TEMPLATE, $config->{region}, $config->{account}, $name;

  croak sprintf 'Queue [%s] identity not verified', $name
    if !$arn || $arn ne $expected;

  my $tags = $sqs->list_queue_tags($url);
  $sqs->check_result( message => 'ERROR: could not list queue tags [%s]', params => [$name] );

  croak sprintf 'Queue [%s] ownership not established', $name
    if !ref $tags || reftype($tags) ne 'HASH' || ( $tags->{CreatedBy} // q{} ) ne owner_tag($config);

  foreach my $key (qw(ApproximateNumberOfMessages ApproximateNumberOfMessagesDelayed ApproximateNumberOfMessagesNotVisible)) {
    my $count = $attributes->{$key};

    croak sprintf 'Queue [%s] message count unknown (%s)', $name, $key
      if !defined $count || ref $count || $count !~ /\A[0-9]+\z/xsm;

    croak sprintf 'Queue [%s] contains messages (%s)', $name, $key
      if $count != 0;
  }

  my $sources = $sqs->list_dead_letter_source_queues($url);
  $sqs->check_result( message => 'ERROR: could not list sources for queue [%s]', params => [$name] );

  croak sprintf 'Queue [%s] source queues not fully verified', $name
    if !ref $sources
    || reftype($sources) ne 'HASH'
    || length( $sources->{NextToken} // q{} )
    || ( exists $sources->{queueUrls} && ( !ref $sources->{queueUrls} || reftype( $sources->{queueUrls} ) ne 'ARRAY' ) );

  return {
    url     => $url,
    arn     => $arn,
    sources => $sources->{queueUrls} // [],
    redrive => $attributes->{RedrivePolicy},
  };
}

########################################################################
sub _inspect_queue_group {
########################################################################
  my ( $self, $sqs, $members ) = @_;

  my @live = map { scalar $self->_inspect_teardown_queue( $sqs, $_->[1] ) } @{$members};
  my ( $main, $dlq ) = @live;

  if ( $main && length( $main->{redrive} // q{} ) ) {
    my $policy = decode_json( $main->{redrive} );

    croak 'Live redrive target does not match configured DLQ'
      if !$dlq
      || !ref $policy
      || reftype($policy) ne 'HASH'
      || ( $policy->{deadLetterTargetArn} // q{} ) ne $dlq->{arn};
  }

  croak 'Main queue is a dead-letter queue for another source'
    if $main && @{ $main->{sources} };

  if ($dlq) {
    croak 'DLQ has a redrive target of its own'
      if length( $dlq->{redrive} // q{} );

    croak 'DLQ is used by another source queue'
      if any { !$main || !defined $_ || $_ ne $main->{url} } @{ $dlq->{sources} };
  }

  return \@live;
}

########################################################################
sub _queue_teardown_wait {
########################################################################
  sleep 60;

  return;
}

########################################################################
sub _delete_queues {
########################################################################
  my ( $self, $confirm_all ) = @_;

  my $config = $self->get_config;
  my $queue  = $config->{queue} // {};
  my $dlq    = $config->{dlq}   // {};

  return
    if !$queue->{name} || retain_resource( $queue, $TRUE );

  my @members  = ( [ 'SQS queue', $queue->{name} ] );
  my $dlq_name = $dlq->{name};
  $dlq_name //= sprintf '%s-dlq', $queue->{name}
    if exists $queue->{max_receive_count};

  push @members, [ 'SQS dead-letter queue', $dlq_name ]
    if $dlq_name;

  my $dryrun = $self->get_dryrun;
  my $sqs    = $self->fetch_sqs;
  my $live;

  my $verified = eval {
    croak 'Stack account and region are required for queue deletion'
      if !$config->{account} || !$config->{region};

    croak 'Use queue.retain for both queues; dlq.retain is not supported'
      if exists $dlq->{retain};

    croak 'Configured DLQ does not match an active queue configuration'
      if $dlq_name && !exists $queue->{max_receive_count};

    croak 'Main queue and DLQ must have different names'
      if $dlq_name && $dlq_name eq $queue->{name};

    $live = $self->_inspect_queue_group( $sqs, \@members );

    return $TRUE;
  };

  if ( !$verified ) {
    $self->_retain_queue_group( \@members, $EVAL_ERROR );
    return;
  }

  if ( !$dryrun && any { defined $_ } @{$live} ) {
    confirm_teardown( 'sqs: delete empty queue group [%s]?', $queue->{name} )
      if $confirm_all;

    $self->log_info( 'sqs: observing queue group [%s] for three minutes; all producers must be stopped', $queue->{name} );

    $verified = eval {
      foreach my $sample ( 1 .. 3 ) {
        $self->_queue_teardown_wait;

        my $current = $self->_inspect_queue_group( $sqs, \@members );
        foreach my $index ( 0 .. $#members ) {
          croak 'Queue group changed during observation'
            if ( ( $live->[$index] // {} )->{url} // q{} ) ne ( ( $current->[$index] // {} )->{url} // q{} );
        }
        $live = $current;
      }

      return $TRUE;
    };

    if ( !$verified ) {
      $self->_retain_queue_group( \@members, $EVAL_ERROR );
      return;
    }
  }

  # Delete the main queue first. A failed request must not remove its DLQ.
  foreach my $index ( 0 .. $#members ) {
    my $member  = $members[$index];
    my $details = $live->[$index];

    if ( !$details ) {
      _teardown_result( @{$member}, $FALSE, $FALSE );
      next;
    }

    if ($dryrun) {
      _teardown_record( @{$member}, 'Proposed', 'Subject to three minutes of zero message counts' );
      next;
    }

    $sqs->delete_queue( $details->{url} );
    $sqs->check_result( message => 'ERROR: could not delete queue [%s]', params => [ $member->[1] ] );
    _teardown_result( @{$member}, $FALSE, $TRUE );
  }

  if ( !$dryrun ) {
    delete @{$queue}{qw(url arn)};
    delete @{$dlq}{qw(url arn)};
  }

  return;
}

########################################################################
sub _retain_queue_group {
########################################################################
  my ( $self, $members, $error ) = @_;

  $self->log_warn( 'sqs: retaining queue group: %s', $error );

  my ($reason) = split /\n/xsm, $error;
  $reason =~ s/\s+at\s+.*\s+line\s+\d+.*\z//xsm;

  foreach my $member ( @{$members} ) {
    _teardown_record( @{$member}, 'Retained', $reason );
  }

  return;
}

########################################################################
sub _delete_certificate {
########################################################################
  my ( $self, $task_name, $confirm_all ) = @_;

  my $config = $self->get_config;

  my $dryrun = $self->get_dryrun;

  my $task = $config->{tasks}->{$task_name};
  my $arn  = certificate_arn( $config, $task );

  return
    if !$arn;

  if ( retain_resource( $config->{certificate} // {}, $TRUE ) ) {
    _teardown_record( 'ACM certificate', $arn, 'Retained', 'Retention enabled' );
    $self->log_warn( 'acm: certificate [%s] retained by configuration...%s', $arn, $dryrun );
    return;
  }

  if ( !arn_in_scope( $config, $arn, 'acm' ) ) {
    _teardown_record( 'ACM certificate', $arn, 'Retained', 'Outside stack account or region' );
    $self->log_warn( 'acm: certificate [%s] outside stack account or region...retaining', $arn );
    return;
  }

  my $acm  = $self->fetch_acm;
  my $cert = $acm->describe_certificate( $arn, 'Certificate' );

  my $found = $acm->check_result(
    message => 'ERROR: could not describe certificate [%s]',
    params  => [$arn],
    regexp  => qr/ResourceNotFoundException/xsm,
  );

  if ($found) {
    croak sprintf 'ERROR: no certificate details for [%s]', $arn
      if !$cert;

    my $domain = $config->{domain} // $task->{domain};
    if ( !$domain || ( $cert->{DomainName} // q{} ) ne $domain ) {
      _teardown_record( 'ACM certificate', $arn, 'Retained', 'Domain does not match' );
      $self->log_warn( 'acm: certificate [%s] does not match stack domain...retaining', $arn );
      return;
    }

    my $tags = $acm->list_tags_for_certificate($arn);
    $acm->check_result( message => 'ERROR: could not list tags for certificate [%s]', $arn );

    if ( !has_owner_tag( $config, $tags ) ) {
      _teardown_record( 'ACM certificate', $arn, 'Retained', 'Ownership not established' );
      $self->log_warn( 'acm: certificate [%s] ownership cannot be established...retaining', $arn );
      return;
    }

    if ( @{ $cert->{InUseBy} // [] } ) {
      _teardown_record( 'ACM certificate', $arn, 'Retained', 'Certificate still in use' );
      $self->log_warn( 'acm: certificate [%s] is still in use...retaining', $arn );
      return;
    }

    confirm_teardown( 'acm: delete certificate [%s]?', $arn )
      if $confirm_all;

    $self->log_warn( 'acm: certificate [%s] will be deleted...%s', $arn, $dryrun );

    if ($dryrun) {
      _teardown_result( 'ACM certificate', $arn, $dryrun );
      return;
    }

    $acm->delete_certificate($arn);

    my $deleted = $acm->check_result(
      message => 'ERROR: could not delete certificate [%s]',
      params  => [$arn],
      regexp  => qr/ResourceInUseException|ResourceNotFoundException/xsm,
    );

    if ( !$deleted && $acm->get_error =~ /ResourceInUseException/xsm ) {
      _teardown_record( 'ACM certificate', $arn, 'Retained', 'Certificate still in use' );
      $self->log_warn( 'acm: certificate [%s] is still in use...retaining', $arn );
      return;
    }
    _teardown_result( 'ACM certificate', $arn, $dryrun, $deleted );
  }
  else {
    _teardown_result( 'ACM certificate', $arn, $FALSE, $FALSE );
    $self->log_warn( 'acm: certificate [%s] no longer exists', $arn );
  }

  return
    if $dryrun;

  delete @{ $config->{certificate} }{qw(arn owner)};
  delete $config->{certificate_arn}
    if ( $config->{certificate_arn} // q{} ) eq $arn;
  delete $task->{certificate_arn}
    if ( $task->{certificate_arn} // q{} ) eq $arn;

  return;
}

########################################################################
sub _delete_cluster {
########################################################################
  my ( $self, $confirm_all, $service_name, $type ) = @_;

  my ( $config, $dryrun, $tasks, $cluster ) = $self->common_args(qw(config dryrun tasks cluster));

  my $cluster_name = ( $cluster // {} )->{name};

  if ( !$cluster_name ) {
    $self->log_warn('cluster: no cluster defined in configuration...skipping deletion');
    return;
  }

  my $confirmed = $confirm_all ? confirm_teardown( 'cluster: delete cluster: [%s]', $cluster_name ) : $TRUE;

  if ($confirmed) {
    my $ecs = $self->fetch_ecs;

    if ( !$self->_teardown_cluster ) {
      $self->log_warn( 'cluster: [%s] does not exist or is INACTIVE...skipping deletion', $cluster_name );
      _teardown_result( 'ECS cluster', $cluster_name, $FALSE, $FALSE );
      delete $config->{cluster}
        if !$dryrun;
      return;
    }

    $self->log_warn( 'cluster: [%s] will be deleted...%s', $cluster_name, $dryrun );

    if ( !$dryrun ) {
      my $result  = $ecs->delete_cluster($cluster_name);
      my $deleted = $ecs->check_result(
        message => 'ERROR: could not delete cluster: [%s]',
        params  => [$cluster_name],
        regexp  => qr/nosuchentity|ClusterNotFoundException/xmsi,
        warn    => $TRUE,
      );

      $self->log_warn( 'cluster: [%s] deleted successfully...status: [%s]',
        $cluster_name, ( $result // {} )->{cluster}->{status} // 'absent' );

      _teardown_result( 'ECS cluster', $cluster_name, $dryrun, $deleted );
      delete $config->{cluster};
    }
    else {
      _teardown_result( 'ECS cluster', $cluster_name, $dryrun );
    }
  }
  else {
    $self->log_warn( 'cluster: deletion skipped...%s', $dryrun );
  }
  return;
}

########################################################################
sub _delete_alias_record {
########################################################################
  my ( $self, $confirm_all, $service_name, $type ) = @_;

  my ( $config, $dryrun, $tasks, $alb ) = $self->common_args(qw(config dryrun tasks alb));

  my $domain = $config->{domain};

  return  # belt & suspenders...we should never get here
    if !$domain;

  my $confirmed = $confirm_all ? confirm_teardown( 'route53: delete alias record for: [%s]', $domain ) : $TRUE;

  if ($confirmed) {
    $self->remove_alias_record( $alb->{arn} );
  }
  else {
    $self->log_warn( 'route53: alias record deletion skipped...%s', $dryrun );
  }

  return;
}

########################################################################
sub _delete_service {
########################################################################
  my ( $self, $confirm_all, $service_name, $type ) = @_;

  my ( $config, $dryrun, $tasks ) = $self->common_args(qw(config dryrun tasks));

  my $cluster = $self->_teardown_cluster;

  if ( !$cluster ) {
    _teardown_result( 'ECS service', $service_name, $FALSE, $FALSE );
    return;
  }

  my $cluster_name = $cluster->{clusterName};
  my $ecs          = $self->fetch_ecs;

  my $services = $ecs->list_services( $cluster_name, 'serviceArns' );
  $ecs->check_result( message => 'ERROR: could not list services for cluster: [%s]', $cluster_name );

  if ( !any {m{/\Q$service_name\E\z}xsm} @{ $services // [] } ) {
    _teardown_result( 'ECS service', $service_name, $FALSE, $FALSE );
    $self->log_warn( 'service: [%s] not found in cluster [%s]...skipping deletion', $service_name, $cluster_name );
    return;
  }

  my $confirmed = $confirm_all ? confirm_teardown( 'service: delete %s service?', $type ) : $TRUE;

  if ($confirmed) {

    $self->log_warn( 'service: [%s] will be deleted...%s', $service_name, $dryrun );

    if ( !$dryrun ) {
      my $ecs = $self->fetch_ecs;

      $ecs->delete_service( $cluster_name, $service_name, $FALSE );

      my $deleted = $ecs->check_result(
        message => 'ERROR: could not delete ECS service: [%s]',
        params  => [$service_name],
        regexp  => qr/notfound/xsmi,
        warn    => $TRUE,
      );
      _teardown_result( 'ECS service', $service_name, $dryrun, $deleted );
    }
    else {
      _teardown_result( 'ECS service', $service_name, $dryrun );
    }
  }
  else {
    $self->log_warn( 'service: deletion skipped...%s', $dryrun );
  }

  return;
}

########################################################################
sub _delete_task_definitions {
########################################################################
  my ( $self, $confirm_all, $task_name ) = @_;

  my ( $config, $dryrun, $tasks ) = $self->common_args(qw(config dryrun tasks));

  my $confirmed = $confirm_all ? confirm_teardown( 'task: delete all task definitions for: [%s]', $task_name ) : $TRUE;

  if ($confirmed) {
    my $ecs = $self->fetch_ecs;

    my $family = $tasks->{$task_name}->{family} // $task_name;

    my $count    = 0;
    my $retained = 0;
    foreach my $status (qw(INACTIVE ACTIVE)) {
      my $definitions = $ecs->list_task_definitions( $family, 'taskDefinitionArns', $status );
      $ecs->check_result( message => 'ERROR: could not list task definitions for: [%s]', $task_name );

      my @definitions;

      foreach my $arn ( grep {m{/\Q$family\E:\d+\z}xsm} @{ $definitions // [] } ) {
        my $taskdef = $ecs->describe_task_definition( $arn, 'taskDefinition' );
        $ecs->check_result( message => 'ERROR: could not describe task definition [%s]', $arn );

        if ( $taskdef && $self->owns_task_definition($taskdef) ) {
          push @definitions, $arn;
        }
        else {
          ++$retained;
        }
      }

      next if !@definitions;

      $count += scalar @definitions;

      $self->log_warn( 'task: %s definitions for [%s] will be deleted...%s', $status, $task_name, $dryrun );

      if ( !$dryrun ) {
        $ecs->delete_task_definitions( \@definitions, $status eq 'INACTIVE' );
        $ecs->check_result( message => 'ERROR: could not delete task definitions' );
      }
    }

    if ($count) {
      _teardown_result( 'Task definition family', $family, $dryrun, $count );
    }
    else {
      _teardown_record( 'Task definition family', $family, 'Absent', 'No ACTIVE or INACTIVE revisions found' );
    }

    if ($retained) {
      $self->log_warn( 'task: retaining %d definition(s) for [%s] registered by another stack', $retained, $family );
      _teardown_record(
        'Task definitions',
        sprintf( '%s (%d)', $family, $retained ),
        'Retained', 'Registered by another stack'
      );
    }

    delete $tasks->{$task_name}->{arn}
      if !$dryrun;
  }
  else {
    $self->log_warn( 'task: definition deletion skipped...%s', $dryrun );
  }

  return;
}

########################################################################
sub _delete_scheduled_task {
########################################################################
  my ( $self, $confirm_all, $task_name, $type ) = @_;

  my ( $config, $dryrun, $tasks ) = $self->common_args(qw(config dryrun tasks));

  ######################################################################
  # -- delete schedule task
  ######################################################################
  my $confirmed = $confirm_all ? confirm_teardown( 'Delete scheduled task: [%s]', $task_name ) : $TRUE;

  if ($confirmed) {
    my $bus        = $tasks->{$task_name}->{event_bus_name} // 'default';
    my $rule_name  = $self->create_default( 'rule-name', $task_name );
    my $rule_id    = $self->create_default( 'rule-id',   $task_name );
    my $rule_key   = "$bus/$rule_name";
    my $target_key = "$rule_key/$rule_id";

    if ( my $cluster = $self->rule_cluster_conflict($task_name) ) {
      $self->log_warn( 'scheduled task: rule [%s] belongs to cluster [%s]...retaining', $rule_name, $cluster );
      _teardown_record( 'EventBridge rule',   $rule_key,   'Retained', 'Used by another stack' );
      _teardown_record( 'EventBridge target', $target_key, 'Retained', 'Used by another stack' );
      return;
    }

    if ( !$self->_teardown_rule($task_name) ) {
      _teardown_result( 'EventBridge rule',   $rule_key,   $FALSE, $FALSE );
      _teardown_result( 'EventBridge target', $target_key, $FALSE, $FALSE );
      return;
    }

    # -- delete target event
    my $events = $self->fetch_events;
    $events->set_event_bus_name( $tasks->{$task_name}->{event_bus_name} // 'default' );

    $self->log_warn( 'scheduled task: [%s] will be deleted...%s', $task_name, $dryrun );

    ####################################################################
    # -- remove target
    ####################################################################
    if ( !$dryrun ) {
      $self->log_warn( 'scheduled task: deleting target for rule: [%s:%s]', $rule_name, $rule_id );
      $events->remove_targets( $rule_name, $rule_id );
      my $target_deleted = $events->check_result(
        message => 'ERROR: could not remove target for rule: [%s], id: [%s]',
        params  => [ $rule_name, $rule_id ],
        regexp  => qr/\bResourceNotFoundException\b/xsm
      );

      ####################################################################
      # -- delete rule
      ####################################################################
      _teardown_result( 'EventBridge target', $target_key, $dryrun, $target_deleted );
      $self->log_warn( 'scheduled task: deleting rule: [%s]', $rule_name );
      $events->delete_rule($rule_name);
      my $rule_deleted = $events->check_result(
        message => 'ERROR: could not remove rule: [%s]',
        params  => [$rule_name],
        regexp  => qr/ResourceNotFoundException/xsm
      );
      _teardown_result( 'EventBridge rule', $rule_key, $dryrun, $rule_deleted );

      $self->log_warn( 'scheduled task: [%s] successfully deleted...', $task_name );
    }
    else {
      _teardown_result( 'EventBridge rule',   $rule_key,   $dryrun );
      _teardown_result( 'EventBridge target', $target_key, $dryrun );
    }
  }
  else {
    $self->log_warn( 'event deletion skipped...%s', $dryrun );
  }

  return;
}

########################################################################
sub _delete_roles {
########################################################################
  my ( $self, $confirm_all ) = @_;

  my ( $config, $dryrun ) = $self->common_args(qw(config dryrun));
  my $cluster_name = ( $config->{cluster} // {} )->{name} // $self->create_default('cluster-name');

  my $confirmed = $confirm_all ? confirm_teardown( 'iam: delete roles & policies for cluster: [%s]?', $cluster_name ) : $TRUE;

  ######################################################################
  # -- delete roles & policies
  ######################################################################
  if ($confirmed) {

    my $iam = $self->fetch_iam();

    my @roles = ( 'role', 'task_role', defined $config->{events_role} ? 'events_role' : () );

    foreach my $r (@roles) {
      my $role = $config->{$r};
      my ( $role_arn, $role_name, $policy_name ) = @{$role}{qw(arn name policy_name)};

      if ( !defined $role_name && !defined $role_arn ) {
        $self->log_warn('iam: role not defined in configuration...skipping deletion');
        delete $role->{arn};
        next;
      }

      ####################################################################
      # -- delete role policy
      ####################################################################
      $self->log_warn( 'iam: role: [%s] and policy: [%s] will be deleted...%s', $role_name, $policy_name, $dryrun );

      my $role_key   = $role_name // $role_arn;
      my $policy_key = sprintf '%s/%s', $role_key, $policy_name // q{};

      if ( !$dryrun ) {
        if ($policy_name) {
          $iam->delete_role_policy( $role_name, $policy_name );
          my $deleted = $iam->check_result(
            message => 'ERROR: could not delete role policy: [%s]',
            params  => [$policy_name],
            regexp  => qr/nosuchentity/xsmi
          );
          _teardown_result( 'IAM inline policy', $policy_key, $dryrun, $deleted );
        }

        delete $role->{policy_name};

        ####################################################################
        # -- delete role
        ####################################################################
        $iam->delete_role($role_name);
        my $deleted = $iam->check_result(
          message => 'ERROR: could not delete role: [%s]',
          params  => [$role_name],
          regexp  => qr/nosuchentity/xsmi
        );

        _teardown_result( 'IAM role', $role_key, $dryrun, $deleted );
        delete $role->{name};
        delete $role->{arn};
      }
      else {
        _teardown_result( 'IAM role',          $role_key,   $dryrun );
        _teardown_result( 'IAM inline policy', $policy_key, $dryrun )
          if $policy_name;
      }
    }
  }
  else {
    $self->log_warn( 'iam: role & policy deletion skipped...%s', $dryrun );
  }

  return;
}

########################################################################
sub _delete_log_group {
########################################################################
  my ( $self, $confirm_all, $task_name ) = @_;

  my ( $config, $dryrun, $tasks ) = $self->common_args(qw(config dryrun tasks));

  my ( $log_group, $log_group_arn ) = @{ $config->{log_group} // {} }{qw(name arn)};

  if ( !$log_group && !$log_group_arn ) {
    $self->log_warn('logs: log group not defined in configuration file...skipping deletion');
    return;
  }

  my $confirmed = $confirm_all ? confirm_teardown( 'logs: delete log group: [%s]?', $log_group ) : $TRUE;

  if ( !$confirmed ) {
    $self->log_warn('log: log group deletion skipped...');
    return;
  }

  my $logs = $self->fetch_logs();
  if ( !$log_group ) {
    $log_group = ( split /:/xsm, $log_group_arn )[-1];
  }

  $self->log_warn( 'logs: log group: [%s] will be deleted...%s', $log_group, $dryrun );

  if ($dryrun) {
    _teardown_result( 'Log group', $log_group, $dryrun );
    return;
  }

  $logs->delete_log_group($log_group);

  my $deleted = $logs->check_result(
    message => 'ERROR: could not delete log group: %s',
    params  => [$log_group],
    regexp  => qr/notfound/xsmi
  );

  _teardown_result( 'Log group', $log_group, $dryrun, $deleted );
  delete $config->{log_group};

  return;
}

########################################################################
sub _delete_security_group {
########################################################################
  my ( $self, $confirm_all, $task_name ) = @_;

  my ( $config, $dryrun, $security_groups, $tasks ) = $self->common_args(qw(config dryrun security_groups tasks));

  my $ec2 = $self->fetch_ec2;

  my $sg_id = ( $security_groups->{fargate} // {} )->{group_id};

  if ( !$sg_id ) {
    $self->log_warn('ec2: no security group defined in configuration...skipping deletion');
    return;
  }

  my $alb_arn = ( $config->{alb} // {} )->{arn};

  if ( !$dryrun && $alb_arn ) {
    my $elb = $self->fetch_elbv2;
    my $alb = $elb->describe_load_balancer($alb_arn);
    $elb->check_result(
      message => 'ERROR: could not describe ALB [%s]',
      params  => [$alb_arn],
      regexp  => qr/LoadBalancerNotFound/xsm,
    );

    if ( $alb && any { $_ eq $sg_id } @{ $alb->{SecurityGroups} // [] } ) {
      _teardown_record( 'Task security group', $sg_id, 'Retained', 'Attached to retained ALB' );
      $self->log_warn( 'ec2: security group [%s] is attached to retained ALB [%s]...retaining', $sg_id, $alb_arn );
      return;
    }
  }

  my $confirmed = $confirm_all ? confirm_teardown( 'ec2: delete security_group: [%s]?', $sg_id ) : $TRUE;

  if ($confirmed) {
    my %filesystems = %{ $security_groups->{fargate}->{efs_ingress} // {} };

    foreach my $task ( values %{$tasks} ) {
      my $efs = $task->{efs};
      $filesystems{ $efs->{id} } = $efs
        if $efs && $efs->{authorize_ingress} && $efs->{id};
    }

    foreach my $id ( sort keys %filesystems ) {
      $self->log_warn( 'ec2: ingress to EFS [%s] will be revoked...%s', $id, $dryrun );

      $self->revoke_efs_ingress( $sg_id, $filesystems{$id} )
        if !$dryrun;
    }

    if ( $config->{efs} ) {
      my $group;
      my $verified = eval {
        $group = $self->find_efs_group;
        $TRUE;
      };

      $self->log_warn( 'efs: skipping ingress revocation for unverified EFS security group: %s', $EVAL_ERROR )
        if !$verified;

      if ($group) {
        $self->log_warn( 'ec2: ingress to managed EFS group [%s] will be revoked...%s', $group, $dryrun );

        if ( !$dryrun ) {
          $ec2->revoke_security_group_ingress(
            group_id     => $group,
            protocol     => 'tcp',
            port         => $DEFAULT_EFS_PORT,
            source_group => $sg_id,
          );
          $ec2->check_result(
            message => 'ERROR: could not revoke EFS ingress [%s]',
            params  => [$group],
            regexp  => qr/InvalidPermission.NotFound/xsm
          );
        }
      }
    }

    $self->log_warn( 'ec2: security group: [%s] will be deleted...%s', $sg_id, $dryrun );

    if ( !$dryrun ) {

      my $tries = 0;
      my $deleted;
      while ($TRUE) {
        $ec2->delete_security_group($sg_id);

        $deleted = $ec2->check_result(
          message => 'ERROR: could not delete security_group: %s',
          params  => [$sg_id],
          regexp  => qr/notfound|dependency/xsmi
        );

        last if !$ec2->get_error || $ec2->get_error !~ /dependency/xsmi;

        croak sprintf 'ERROR: security group [%s] still has dependencies', $sg_id
          if ++$tries >= 120;

        sleep 2;

        # Repeat about every 30 seconds.
        $self->log_info( 'ec2: waiting for ENI to release security group...%ds', 2 * $tries )
          if $tries == 1 || $tries % 15 == 0;
      }

      _teardown_result( 'Task security group', $sg_id, $dryrun, $deleted );
      delete $security_groups->{fargate};
    }
    else {
      _teardown_result( 'Task security group', $sg_id, $dryrun );
    }

  }
  else {
    $self->log_warn( 'ec2: security group deletion skipped...%s', $dryrun );
  }

  return;
}

########################################################################
sub _delete_target_group {
########################################################################
  my ( $self, $confirm_all, $task_name ) = @_;

  my ( $tasks, $dryrun ) = $self->common_args(qw(tasks dryrun));

  my $elbv2 = $self->fetch_elbv2;

  my $target_group_arn = $tasks->{$task_name}->{target_group_arn};

  if ( !$target_group_arn ) {
    $self->log_warn('elbv2: no target group defined in configuration...skipping target group deletion');
    return $FALSE;
  }

  my $confirmed = $confirm_all ? confirm_teardown( 'elbv2: delete target group for task: [%s]', $task_name ) : $TRUE;

  if ($confirmed) {
    $self->log_warn( 'elbv2: target group for task: [%s] will be removed...%s', $task_name, $dryrun );

    if ( !$dryrun ) {
      $elbv2->delete_target_group($target_group_arn);
      my $deleted = $elbv2->check_result(
        message => 'ERROR: could not delete target group: [%s]',
        params  => [$target_group_arn],
        regexp  => qr/TargetGroupNotFound/xsm
      );

      _teardown_result( 'Target group', $target_group_arn, $dryrun, $deleted );
      delete $tasks->{$task_name}->{target_group_arn};
      delete $tasks->{$task_name}->{target_group_name};
    }
    else {
      _teardown_result( 'Target group', $target_group_arn, $dryrun );
    }
  }
  else {
    $self->log_warn( 'elbv2: target group deletion skipped...%s', $dryrun );
  }

  return;
}

########################################################################
sub _delete_http {
########################################################################
  my ( $self, $confirm_all, $task_name ) = @_;

  my ( $config, $tasks, $dryrun, $security_groups ) = $self->common_args(qw(config tasks dryrun security_groups));

  my $alb_config = $config->{alb};
  my $alb_arn    = $alb_config->{arn};

  if ( !$alb_arn && !$alb_config->{delete_pending} ) {
    _teardown_record(
      'ALB security group',
      ( $security_groups->{alb} // {} )->{group_id},
      'Remaining', 'No ALB in configuration; security group not deleted'
    );
    $self->log_warn('elbv2: no ALB in config...skipping ALB teardown');
    return $FALSE;
  }

  my $type = $tasks->{$task_name}->{type};

  if ( !$alb_arn || !$self->alb_exists($alb_arn) ) {
    _teardown_result( 'ALB', $alb_arn, $FALSE, $FALSE );
    $self->log_warn( 'elbv2: ALB: [%s] no longer exists', $alb_arn // q{} );

    # Only recover a security group after a verified deletion was started.
    my $owned = $alb_config->{delete_pending}
      && ( $alb_config->{owner} // q{} ) eq owner_tag($config);
    if ($owned) {
      my $confirmed = $confirm_all ? confirm_teardown('elbv2: remove remaining ALB security group?') : $TRUE;

      return
        if !$confirmed;

      $self->_delete_alb_security_group($task_name);
    }
    else {
      _teardown_record(
        'ALB security group',
        ( $security_groups->{alb} // {} )->{group_id},
        'Remaining', 'No verified ALB deletion; security group not deleted'
      );
    }

    if ( !$dryrun ) {
      delete $alb_config->{arn};
      delete $alb_config->{delete_pending};
      delete $alb_config->{owner};
      delete $alb_config->{attached_task_sg};
    }

    return;
  }

  my $target_group_arn = $tasks->{$task_name}->{target_group_arn};

  if ( !$target_group_arn && !$alb_config->{delete_pending} ) {
    _teardown_record( 'ALB', $alb_arn, 'Remaining', 'No target group in configuration; deletion skipped' );
    $self->log_warn('elbv2: no target group in config...skipping ALB teardown');
    return $FALSE;
  }

  my $confirmed = $confirm_all ? confirm_teardown( 'elbv2: delete %s service?', $type ) : $TRUE;

  return
    if !$confirmed;

  my $owned  = $self->is_our_alb( alb_arn => $alb_arn );
  my $retain = retain_resource( $alb_config, $FALSE );
  my $shared = $owned && !$retain && ( !$target_group_arn || $self->alb_is_shared( $alb_arn, $target_group_arn ) );

  if ( !$owned || $retain || $shared ) {
    my $reason = !$owned ? 'ownership not established' : $retain ? 'retention enabled' : 'shared by other services';
    _teardown_record( 'ALB',                $alb_arn,                                      'Retained', $reason );
    _teardown_record( 'ALB security group', ( $security_groups->{alb} // {} )->{group_id}, 'Retained', 'ALB retained' );
    $self->log_warn( 'elbv2: ALB [%s] retained (%s)', $alb_arn, $reason );

    $confirmed = $confirm_all ? confirm_teardown( 'elbv2: delete listener rules on ALB: [%s]?', $alb_arn ) : $TRUE;

    if ($confirmed) {
      $self->remove_listener_rules( $alb_arn, $target_group_arn )
        if $target_group_arn;

      # Detach only a task security group we explicitly attached.
      my $attached = $alb_config->{attached_task_sg};
      if ( $attached && !$dryrun && !$shared ) {
        my $elb  = $self->fetch_elbv2;
        my $info = $elb->describe_load_balancer($alb_arn);
        $elb->check_result( message => 'ERROR: could not describe ALB [%s]', $alb_arn );

        my @groups = grep { $_ ne $attached } @{ $info->{SecurityGroups} // [] };

        if ( @groups && @groups != @{ $info->{SecurityGroups} // [] } ) {
          $elb->set_security_groups( $alb_arn, @groups );
          $elb->check_result( message => 'ERROR: could not detach task security group from [%s]', $alb_arn );
        }

        delete $alb_config->{attached_task_sg}
          if @groups;
      }
    }

    return;
  }

  $confirmed = $confirm_all ? confirm_teardown( 'elbv2: delete ALB: [%s]?', $alb_arn ) : $TRUE;

  return
    if !$confirmed;

  $self->log_warn( 'elbv2: ALB: [%s] and its listener rules will be deleted...%s', $alb_arn, $dryrun );

  if ( !$dryrun ) {
    my $elbv2 = $self->fetch_elbv2;

    # Retain ownership and resource identifiers until cleanup completes.
    $alb_config->{owner}          = owner_tag($config);
    $alb_config->{delete_pending} = $TRUE;

    $elbv2->delete_load_balancer($alb_arn);
    my $deleted = $elbv2->check_result(
      message => 'could not delete load balancer: [%s]',
      params  => [$alb_arn],
      regexp  => qr/LoadBalancerNotFound/xsm
    );

    log_die( $self, 'elbv2: deletion of ALB: [%s] may have failed or has not completed yet.', $alb_arn )
      if !$self->wait_for_alb_delete();

    _teardown_result( 'ALB', $alb_arn, $dryrun, $deleted );
    $self->log_warn( 'elbv2: successfully deleted ALB: [%s]', $alb_arn );
  }
  else {
    _teardown_result( 'ALB', $alb_arn, $dryrun );
  }

  $self->_delete_alb_security_group($task_name);

  if ( !$dryrun ) {
    delete $alb_config->{arn};
    delete $alb_config->{delete_pending};
    delete $alb_config->{owner};
    delete $alb_config->{attached_task_sg};
  }

  return;
}

########################################################################
sub _delete_alb_security_group {
########################################################################
  my ( $self, $task_name ) = @_;

  my ( $security_groups, $dryrun, $tasks ) = $self->common_args(qw(security_groups dryrun tasks));

  my $alb_sg = ( $security_groups->{alb} // {} )->{group_id};

  return
    if !$alb_sg;

  $self->log_warn( 'elbv2: security group for ALB on task: [%s] will be removed...%s', $task_name, $dryrun );

  if ($dryrun) {
    _teardown_result( 'ALB security group', $alb_sg, $dryrun );
    return;
  }

  my $ec2        = $self->fetch_ec2;
  my $fargate_sg = $security_groups->{fargate}->{group_id};

  if ($fargate_sg) {
    foreach my $port ( backend_ingress_ports( $tasks->{$task_name} // {} ) ) {
      $ec2->revoke_security_group_ingress(
        group_id     => $fargate_sg,
        source_group => $alb_sg,
        port         => $port,
        protocol     => 'tcp',
      );
      $ec2->check_result(
        message => 'ERROR: could not revoke ingress from ALB security group: [%s]',
        params  => [$alb_sg],
        regexp  => qr/notfound/xsmi,
      );
    }
  }

  my $tries = 0;
  my $deleted;
  while ($TRUE) {
    $ec2->delete_security_group($alb_sg);
    $deleted = $ec2->check_result(
      message => 'ERROR: could not delete security group: [%s]',
      params  => [$alb_sg],
      regexp  => qr/notfound|dependency/xsmi,
    );

    last if !$ec2->get_error || $ec2->get_error !~ /dependency/xsmi;

    croak sprintf 'ERROR: security group [%s] still has dependencies', $alb_sg
      if ++$tries >= 120;

    sleep 2;
  }

  _teardown_result( 'ALB security group', $alb_sg, $dryrun, $deleted );
  delete $security_groups->{alb};

  return;
}

########################################################################
sub alb_exists {
########################################################################
  my ( $self, $alb_arn ) = @_;

  return
    if !$alb_arn;

  my $elbv2 = $self->fetch_elbv2;
  my $alb   = $elbv2->describe_load_balancer($alb_arn);

  $elbv2->check_result(
    message => 'ERROR: could not describe load balancer [%s]',
    params  => [$alb_arn],
    regexp  => qr/\bLoadBalancerNotFound(?:Exception)?\b/xsm,
  );

  return $alb ? $TRUE : $FALSE;
}

########################################################################
sub wait_for_alb_delete {
########################################################################
  my ($self) = @_;

  my $alb_arn = $self->get_config->{alb}->{arn};

  my $tries = $DEFAULT_ALB_MAX_TRIES;

  while ( $tries-- > 0 ) {
    return $TRUE
      if !$self->alb_exists($alb_arn);

    sleep $DEFAULT_ALB_POLL_SLEEP_TIME;
  }

  return $FALSE;
}

########################################################################
sub is_our_alb {
########################################################################
  my ( $self, %args ) = @_;

  my $arn = $args{alb_arn};

  croak 'usage: is_our_alb(alb_arn => arn)'
    if !$arn;

  my $config = $self->get_config;

  return $FALSE
    if !arn_in_scope( $config, $arn, 'elasticloadbalancing' );

  my $elb = $self->fetch_elbv2;

  my $info = $elb->describe_load_balancer($arn);
  $elb->check_result( message => 'ERROR: could not describe ALB [%s]', $arn );

  return $FALSE
    if !$info || ( $config->{vpc_id} && ( $info->{VpcId} // q{} ) ne $config->{vpc_id} );

  my $descriptions = $elb->describe_tags( $arn, 'TagDescriptions' );
  $elb->check_result( message => 'ERROR: could not describe tags for [%s]', $arn );

  my @tags = map { @{ $_->{Tags} // [] } } @{ $descriptions // [] };

  return has_owner_tag( $config, \@tags );
}

########################################################################
sub _listener {
########################################################################
  my ( $self, %args ) = @_;

  my ( $elb, $alb_arn, $port ) = @args{qw(elb alb_arn port)};
  $port //= '443';

  my ($listener) = $elb->get_listener_by_port( $alb_arn, $port );

  log_die( $self, 'elb: no listener found for port: [%s]', $port )
    if !$listener;

  return $listener;
}

########################################################################
sub remove_alias_record {
########################################################################
  my ( $self, $alb_arn ) = @_;

  my $config = $self->get_config;

  my $dryrun = $self->get_dryrun;

  my $elb = $self->fetch_elbv2;

  my $domain = $config->{domain};

  my $route53 = $self->fetch_route53;

  my $zone_id = $config->{route53}->{zone_id};

  if ( !$alb_arn ) {
    _teardown_record( 'DNS alias', $domain, 'Remaining', 'No ALB ARN; alias not verified' );
    $self->log_warn( 'route53: no ALB ARN for [%s]...skipping alias deletion', $domain );
    return;
  }

  my $alb = $elb->describe_load_balancer($alb_arn);
  $elb->check_result(
    message => 'ERROR: could not describe load balancer [%s]',
    params  => [$alb_arn],
    regexp  => qr/\bLoadBalancerNotFound(?:Exception)?\b/xsm,
  );

  if ( !$alb || !$alb->{DNSName} ) {
    _teardown_record( 'DNS alias', $domain, 'Remaining', 'No ALB DNS name; alias not verified' );
    $self->log_warn( 'route53: no ALB DNS name for [%s]...skipping alias deletion', $domain );
    return;
  }

  my $records = $route53->find_alias_record(
    zone_id     => $zone_id,
    dns_name    => $alb->{DNSName},
    domain_name => $domain,
  );

  $route53->check_result( message => 'ERROR: could not find alias record for [%s]', $domain );

  if ( !$records || !@{$records} ) {
    _teardown_record( 'DNS alias', $domain, 'Absent', 'Matching ALB alias not found' );
    $self->log_warn( 'route53: matching alias record for [%s] not found...skipping deletion', $domain );
    return;
  }

  if ( @{$records} > 1 ) {
    _teardown_record( 'DNS alias', $domain, 'Remaining', 'Multiple matching records; deletion skipped' );
    $self->log_warn( 'route53: multiple matching alias records for [%s]...skipping deletion', $domain );
    return;
  }

  $self->log_warn( 'route53: alias record for: [%s] will be deleted...%s', $domain, $dryrun );

  if ($dryrun) {
    _teardown_result( 'DNS alias', $domain, $dryrun );
    return;
  }

  my $change_batch = {
    ChangeBatch => {
      Changes => [
        { Action            => 'DELETE',
          ResourceRecordSet => $records->[0],
        }
      ]
    }
  };

  $route53->change_resource_record_sets( $zone_id, $change_batch );
  my $deleted = $route53->check_result(
    message => 'ERROR: could not delete alias record for domain: [%s]',
    params  => [$domain],
    regexp  => qr/not\sfound/xsmi,
    warn    => $TRUE,
  );

  _teardown_result( 'DNS alias', $domain, $dryrun, $deleted );

  return;
}

########################################################################
sub get_efs_sgs {
########################################################################
  my ( $self, $efs_config ) = @_;

  my $ec2 = $self->get_ec2;

  my $efs    = $self->fetch_efs();
  my $efs_id = $efs_config->{id};

  my $targets = $efs->describe_mount_targets( $efs_id, 'MountTargets' );
  $efs->check_result( message => 'ERROR: could not describe mount targets for: [%s]', $efs_id );

  my @eni_list = grep { defined $_ && length $_ } map { $_->{NetworkInterfaceId} } @{ $targets // [] };

  my @sgs;

  if (@eni_list) {
    my $interfaces = $ec2->describe_network_interfaces( \@eni_list, 'NetworkInterfaces' );
    $ec2->check_result( message => 'ERROR: could not describe network interfaces for: [%s]', join q{,}, @eni_list );

    my @groups = map { @{ $_->{Groups} // [] } } @{ $interfaces // [] };
    @sgs = map { $_->{GroupId} } @groups;
  }

  return [ uniq @sgs ];
}

########################################################################
sub is_efs_ingress_authorized {
########################################################################
  my ( $self, $efs_config ) = @_;

  my $fargate_sg = $self->get_config->{security_groups}->{fargate}->{group_id};
  my $efs_sgs    = $efs_config->{security_groups};

  my $ec2 = $self->fetch_ec2;

  return
    if !$fargate_sg || !$efs_sgs || !@{$efs_sgs};

  my $rules = $ec2->describe_security_group_rules(
    filters => [ { Name => 'group-id', Values => $efs_sgs } ],
    query   => 'SecurityGroupRules',
  );

  $ec2->check_result( message => 'ERROR: could not describe security group rules for: [%s]', join q{,}, @{$efs_sgs} );

  my %authorized = map { $_->{GroupId} => 1 } grep {
         defined $_->{IsEgress}
      && !$_->{IsEgress}
      && ( $_->{ReferencedGroupInfo}->{GroupId} // q{} ) eq $fargate_sg
      && ( $_->{IpProtocol} // q{} ) eq 'tcp'
      && defined $_->{FromPort}
      && $_->{FromPort} == $DEFAULT_EFS_PORT
      && defined $_->{ToPort}
      && $_->{ToPort} == $DEFAULT_EFS_PORT
  } @{ $rules // [] };

  return !( any { !$authorized{$_} } @{$efs_sgs} );
}

########################################################################
sub authorize_efs_ingress {
########################################################################
  my ( $self, $task_sg, $efs_config ) = @_;

  my $dryrun = $self->get_dryrun;
  my $efs_id = $efs_config->{id};

  my $discovered = $self->get_efs_sgs($efs_config);

  croak sprintf 'ERROR: no mount-target security groups found for EFS [%s]', $efs_id
    if !@{$discovered};

  my $efs_sgs = $efs_config->{security_groups} // $discovered;

  croak 'ERROR: EFS security_groups must be a nonempty array'
    if !ref $efs_sgs || reftype($efs_sgs) ne 'ARRAY' || !@{$efs_sgs};

  my %discovered = map { $_ => 1 } @{$discovered};

  foreach my $group ( @{$efs_sgs} ) {
    croak sprintf 'ERROR: security group [%s] is not attached to an EFS [%s] mount target', $group // q{}, $efs_id
      if !defined $group || !$discovered{$group};
  }

  if ( $self->is_efs_ingress_authorized( { %{$efs_config}, security_groups => $efs_sgs } ) ) {
    $self->log_info( 'efs: ingress to [%s] already authorized...skipping', $efs_id );
    return;
  }

  $self->log_warn( 'efs: authorizing ingress to [%s]...%s', $efs_id, $dryrun ? '(dryrun)' : q{} );

  return
    if $dryrun;

  my $ec2 = $self->fetch_ec2;

  foreach my $efs_sg ( @{$efs_sgs} ) {
    $ec2->authorize_security_group_ingress(
      'group_id'     => $efs_sg,
      'protocol'     => 'tcp',
      'port'         => $DEFAULT_EFS_PORT,
      'source_group' => $task_sg,
    );

    $ec2->check_result(
      message => 'ERROR: could not authorize ingress for: [%s] to EFS: [%s]',
      params  => [ $task_sg, $efs_sg ],
      regexp  => qr/InvalidPermission\.Duplicate|already\sexists/xsmi,
    );
  }

  return;
}

########################################################################
sub revoke_efs_ingress {
########################################################################
  my ( $self, $task_sg, $efs_config ) = @_;

  my $efs_sgs = $self->get_efs_sgs($efs_config);

  my $ec2 = $self->get_ec2;

  foreach my $efs_sg ( @{$efs_sgs} ) {
    my $result = $ec2->revoke_security_group_ingress(
      group_id     => $efs_sg,
      protocol     => 'tcp',
      port         => $DEFAULT_EFS_PORT,
      source_group => $task_sg,
    );

    next if $result || $ec2->get_error =~ /notfound/xsmi;

    croak sprintf "ERROR: could not revoke security group ingress for: [%s]\n%s", $efs_sg, $ec2->get_error;
  }

  return;
}

1;
