#!/usr/bin/env perl

use strict;
use warnings;

use Cwd qw(getcwd);
use Digest::MD5 qw(md5_hex);
use English qw(-no_match_vars);
use File::Temp qw(tempdir);
use JSON;
use Storable qw(dclone);
use Test::More;

our @sleeps;

BEGIN {
  no warnings qw(redefine once);
  *CORE::GLOBAL::sleep = sub { push @sleeps, $_[0]; return $_[0]; };
}

use App::FargateStack::Builder::WafV2;

my $acl_arn = 'arn:aws:wafv2:us-east-1:123456789012:regional/webacl/example-acl/acl-id';
my $alb_arn = 'arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/example/id';
my $other_alb = 'arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/other/other-id';

########################################################################
sub rules {
########################################################################
  my ($name) = @_;

  return [{
    Name      => $name,
    Priority  => 1,
    Statement => { ManagedRuleGroupStatement => { VendorName => 'AWS', Name => $name } },
  }];
}

########################################################################
sub snapshot {
########################################################################
  open my $fh, '<', 'web-acl.json'
    or die "could not read generated ACL: $OS_ERROR";

  local $INPUT_RECORD_SEPARATOR;
  my $json = <$fh>;
  close $fh;

  return decode_json($json);
}

{
  package Local::Waf;

  sub new { return bless { calls => [], associations => [], token => 0 }, shift; }

  sub list_web_acls {
    my ($self) = @_;

    return $self->{remote} ? [$self->{remote}->{WebACL}] : [];
  }

  sub get_web_acl {
    my ($self) = @_;

    return delete $self->{stale}
      if $self->{stale};

    return Storable::dclone($self->{remote});
  }

  sub create_web_acl {
    my ( $self, %args ) = @_;

    push @{ $self->{calls} }, [ create => \%args ];
    $self->{remote} = {
      WebACL => {
        Id => 'acl-id', ARN => $acl_arn, Name => $args{name}, Rules => $args{rules},
        DefaultAction => { Allow => {} }, VisibilityConfig => { MetricName => 'example' },
      },
      LockToken => 'lock-' . ++$self->{token},
    };

    return { %{ $self->{remote}->{WebACL} }, LockToken => $self->{remote}->{LockToken} };
  }

  sub update_web_acl {
    my ( $self, %args ) = @_;

    push @{ $self->{calls} }, [ update => \%args ];
    die 'stale request token'
      if $self->{remote}->{LockToken} ne $args{lock_token};

    $self->{stale} = Storable::dclone($self->{remote})
      if $self->{delay_update};

    $self->{remote}->{WebACL}->{Rules} = Storable::dclone($args{rules});
    $self->{remote}->{LockToken} = 'lock-' . ++$self->{token};

    return { NextLockToken => $self->{remote}->{LockToken} };
  }

  sub list_resources_for_web_acl { return shift->{associations}; }

  sub associate_web_acl {
    my ( $self, $acl, $alb ) = @_;

    push @{ $self->{calls} }, [ associate => $alb ];

    $self->{error} = shift @{ $self->{association_errors} // [] };

    return
      if $self->{error};

    push @{ $self->{associations} }, $alb;

    return {};
  }

  sub get_error { return shift->{error}; }

  sub check_result {
    my ( $self, @args ) = @_;

    pop @args if @args % 2;

    my %args = @args;

    return 1
      if !$self->{error};

    return 0
      if $args{regexp} && $self->{error} =~ $args{regexp};

    die $self->{error};
  }
}

{
  package Local::Builder;

  use Role::Tiny::With;
  with 'App::FargateStack::Builder::WafV2';

  sub new {
    my ($class) = @_;

    return bless {
      waf => Local::Waf->new,
      config => { app => { name => 'example' }, alb => {
        name => 'example-alb', waf => { name => 'example-acl', enabled => 1, managed_rules => ['base'] },
      } },
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun} // 0; }
  sub get_force { return shift->{force} // 0; }
  sub fetch_wafv2 { return shift->{waf}; }
  sub create_rule_list { return main::rules($_[1]->{managed_rules}->[0]); }
  sub display_diffs { return 'rule diff'; }
  sub get_logger { return shift; }
  sub error { return; }
  sub log_warn { my ( $self, $format, @args ) = @_; push @{ $self->{warnings} }, sprintf $format, @args; return; }
  sub log_info { return; }
  sub log_debug { return; }
  sub inc_required_resources {
    my ( $self, $key, $value ) = @_;

    $self->{required}->{$key} = $value;

    return;
  }
  sub inc_existing_resources { return; }
}

my $dir = tempdir( CLEANUP => 1 );
my $cwd = getcwd();
chdir $dir or die "could not enter test directory: $OS_ERROR";

subtest 'planning and initial creation' => sub {
  my $builder = Local::Builder->new;
  my $waf = $builder->fetch_wafv2;
  my $config = $builder->get_config->{alb}->{waf};

  $builder->{dryrun} = 1;
  is $builder->build_waf, 0, 'plan without an existing ALB';
  ok exists $builder->{required}->{'waf:association'}, 'association included in plan';
  is scalar @{ $waf->{calls} }, 0, 'no AWS mutations during plan';
  ok !-e 'web-acl.json', 'no snapshot before ACL exists';

  $builder->{dryrun} = 0;
  my $ok = eval { $builder->build_waf; 1 };
  ok !$ok, 'apply requires ALB ARN';
  is scalar @{ $waf->{calls} }, 0, 'no AWS mutations without ALB ARN';

  $builder->get_config->{alb}->{arn} = $alb_arn;
  @sleeps = ();
  is $builder->build_waf, 0, 'create ACL and attach intended ALB';
  is_deeply [map { $_->[0] } @{ $waf->{calls} }], [qw(create associate)], 'creation and association';
  is $config->{id}, 'acl-id', 'ID synchronized';
  is $config->{arn}, $acl_arn, 'ARN synchronized';
  is $config->{lock_token}, 'lock-1', 'lock token synchronized';
  is $config->{md5_version}, 2, 'rule digest version recorded';
  is_deeply snapshot(), $waf->{remote}, 'snapshot reflects AWS';
  is scalar @sleeps, 0, 'successful association does not sleep';
};

subtest 'YAML authority and synchronization' => sub {
  my $builder = Local::Builder->new;
  $builder->get_config->{alb}->{arn} = $alb_arn;
  my $waf = $builder->fetch_wafv2;
  my $config = $builder->get_config->{alb}->{waf};

  $builder->build_waf;

  # Local file edits must never control a WAF update.
  open my $fh, '>', 'web-acl.json' or die $OS_ERROR;
  print {$fh} '{"unexpected":"manual edit"}';
  close $fh;
  @{ $waf->{calls} } = ();

  is $builder->build_waf, 0, 'ignore manually edited snapshot';
  is scalar @{ $waf->{calls} }, 0, 'no AWS writes for local snapshot edits';
  is_deeply snapshot(), $waf->{remote}, 'snapshot regenerated';

  $config->{managed_rules} = ['linux'];
  is $builder->build_waf, 0, 'YAML change updates unchanged remote ACL';
  is_deeply $waf->{calls}->[0]->[1]->{rules}, rules('linux'), 'YAML is the rule source';
  is $waf->{calls}->[0]->[1]->{lock_token}, 'lock-1', 'current lock token used';
  is $config->{lock_token}, 'lock-2', 'new lock token saved';
  is_deeply snapshot(), $waf->{remote}, 'updated snapshot synchronized';

  @{ $waf->{calls} } = ();
  $builder->build_waf;
  is scalar @{ $waf->{calls} }, 0, 'repeated apply is idempotent';

  $waf->{remote}->{WebACL}->{Rules} = rules('console-change');
  $waf->{remote}->{LockToken} = 'console-lock';
  my $baseline = dclone($config);
  my $previous = snapshot();

  my $ok = eval { $builder->build_waf; 1 };
  ok !$ok, 'out-of-band change requires force';
  like $EVAL_ERROR, qr/use --force/sm, 'drift diagnostic';
  is scalar @{ $waf->{calls} }, 0, 'no writes without force';
  is_deeply $config, $baseline, 'baseline unchanged after conflict';
  is_deeply snapshot(), $previous, 'snapshot unchanged after conflict';

  $builder->{dryrun} = 1;
  is $builder->build_waf, 0, 'plan reports drift without modifying AWS';
  is scalar @{ $waf->{calls} }, 0, 'no drift overwrite during plan';
  is_deeply $config, $baseline, 'plan does not accept drift as new baseline';

  $builder->{dryrun} = 0;
  $builder->{force} = 1;
  is $builder->build_waf, 0, 'forced overwrite restores YAML rules';
  is $waf->{calls}->[0]->[1]->{lock_token}, 'console-lock', 'force uses live lock token';
  is_deeply $waf->{remote}->{WebACL}->{Rules}, rules('linux'), 'desired rules restored';
  is $config->{lock_token}, 'lock-3', 'baseline refreshed after force';
};

subtest 'adoption and association of existing ACL' => sub {
  my $builder = Local::Builder->new;
  my $waf = $builder->fetch_wafv2;
  my $config = $builder->get_config->{alb}->{waf};
  $builder->get_config->{alb}->{arn} = $alb_arn;
  $waf->create_web_acl( name => 'example-acl', rules => rules('base') );
  $waf->{associations} = [$other_alb];
  @{ $waf->{calls} } = ();

  is $builder->build_waf, 0, 'adopt existing matching ACL';
  is_deeply $waf->{calls}, [[ associate => $alb_arn ]], 'attach intended ALB despite existing association';
  is_deeply $waf->{associations}, [$other_alb, $alb_arn], 'preserve other association';
  is $config->{lock_token}, 'lock-1', 'adoption synchronizes token';

  @{ $waf->{calls} } = ();
  $builder->build_waf;
  is scalar @{ $waf->{calls} }, 0, 'does not reassociate protected ALB';
};

subtest 'legacy baseline and failed synchronization' => sub {
  my $builder = Local::Builder->new;
  $builder->get_config->{alb}->{arn} = $alb_arn;
  my $waf = $builder->fetch_wafv2;
  my $config = $builder->get_config->{alb}->{waf};

  $builder->build_waf;

  delete $config->{md5_version};
  $config->{md5} = md5_hex( JSON->new->pretty->canonical->encode($waf->{remote}) );
  $config->{managed_rules} = ['linux'];

  my $upgraded = eval { $builder->build_waf; 1 };
  like $builder->{warnings}->[-1], qr/YAML\srules\n/xsm, 'differences start on a new line';
  ok !$upgraded, 'legacy baseline cannot authorize replacement of potentially custom rules';
  like $EVAL_ERROR, qr/use --force/sm, 'migration requires explicit overwrite';
  ok !exists $config->{md5_version}, 'legacy baseline retained';

  $builder->{force} = 1;
  is $builder->build_waf, 0, 'explicit overwrite allows YAML migration';
  is $config->{md5_version}, 2, 'legacy digest upgraded';
  $builder->{force} = 0;

  $config->{managed_rules} = ['sql'];
  $waf->{delay_update} = 1;
  my $previous = snapshot();
  my $baseline = dclone($config);

  my $ok = eval { $builder->build_waf; 1 };
  ok !$ok, 'stale read after update not accepted as synchronized';
  like $EVAL_ERROR, qr/update has not propagated/sm, 'actionable propagation diagnostic';
  is_deeply $config, $baseline, 'old baseline retained';
  is_deeply snapshot(), $previous, 'old snapshot retained';

  $waf->{delay_update} = 0;
  is $builder->build_waf, 0, 'subsequent apply adopts propagated desired rules';
  is $config->{lock_token}, 'lock-3', 'propagated lock token saved';
};

subtest 'association retries' => sub {
  my $builder = Local::Builder->new;
  my $waf = $builder->fetch_wafv2;

  $waf->{association_errors} = ['WAFUnavailableEntityException', undef];
  @sleeps = ();

  $builder->associate_web_acl( web_acl_arn => $acl_arn, resource_arn => $alb_arn, waf => $waf, name => 'example' );
  is scalar @sleeps, 1, 'only retryable error sleeps';
  is scalar @{ $waf->{calls} }, 2, 'association retried once';

  $waf->{association_errors} = ['AccessDeniedException'];
  @sleeps = ();

  my $ok = eval {
    $builder->associate_web_acl( web_acl_arn => $acl_arn, resource_arn => $alb_arn, waf => $waf, name => 'example' );
    1;
  };
  ok !$ok, 'unrelated error propagates';
  is scalar @sleeps, 0, 'unrelated error does not retry';
};

chdir $cwd or die "could not restore test directory: $OS_ERROR";

subtest 'WAF disabled' => sub {
  foreach my $enabled ( 'false', 0, undef ) {
    my $builder = Local::Builder->new;
    $builder->get_config->{alb}->{arn} = $alb_arn;
    $builder->get_config->{alb}->{waf}->{enabled} = $enabled;

    $builder->build_waf;
    is scalar @{ $builder->fetch_wafv2->{calls} }, 0, sprintf 'no AWS calls when enabled is [%s]', $enabled // 'undef';
  }

  my $builder = Local::Builder->new;
  $builder->get_config->{alb}->{waf}->{enabled} = 'maybe';

  ok !eval { $builder->build_waf; 1; }, 'invalid value rejected';
  like $EVAL_ERROR, qr/enabled\smust\sbe\strue\sor\sfalse/xsm, 'diagnostic';
};

done_testing;

1;
