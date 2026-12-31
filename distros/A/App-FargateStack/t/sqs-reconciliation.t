#!/usr/bin/env perl

use strict;
use warnings;

use App::SQS;
use App::FargateStack::Builder::SQSQueue;
use English qw(-no_match_vars);
use JSON;
use Test::More;

{
  package Local::SQS;

  use parent qw(App::SQS);

  sub new {
    my ( $class, $queues ) = @_;

    return bless { queues => $queues, writes => [], reads => [] }, $class;
  }

  sub get { return; }

  sub queue_exists {
    my ( $self, $name ) = @_;

    push @{ $self->{reads} }, $name;

    return exists $self->{queues}->{$name} ? "url:$name" : undef;
  }

  sub get_queue_attributes {
    my ( $self, %args ) = @_;

    my $name = substr $args{queue_url}, 4;

    die 'simulated attribute lookup failure'
      if $self->{fail_read};

    return { %{ $self->{queues}->{$name} } };
  }

  sub check_result {
    my ($self) = @_;

    die 'simulated SQS write failure'
      if $self->{error};

    return 1;
  }

  sub get_queue_arn {
    my ( $self, $url ) = @_;

    return $self->{queues}->{ substr $url, 4 }->{QueueArn};
  }

  sub create_queue {
    my ( $self, $queue, $tags ) = @_;

    my $name = $queue->{name};
    my $attributes = $self->queue_attributes( $queue, 1 );

    push @{ $self->{writes} }, [ create => $name, $attributes ];
    $self->{tags}->{$name} = $tags;
    $self->{queues}->{$name} = { %{$attributes}, QueueArn => "arn:aws:sqs:us-east-1:123456789012:$name" };

    return { QueueUrl => "url:$name" };
  }

  sub set_attributes {
    my ( $self, $url, $attributes ) = @_;

    my $name = substr $url, 4;

    push @{ $self->{writes} }, [ update => $name, $attributes ];

    if ( $self->{fail_write} ) {
      $self->{error} = 1;
      return;
    }

    @{ $self->{queues}->{$name} }{ keys %{$attributes} } = values %{$attributes};

    return {};
  }
}

{
  package Local::Builder;

  use Role::Tiny::With;
  with 'App::FargateStack::Builder::SQSQueue';

  sub new {
    my ( $class, $config, $queues ) = @_;

    return bless {
      config => { %{$config}, app => { name => 'example' }, account => '123456789012', region => 'us-east-1' },
      sqs    => Local::SQS->new($queues),
      dryrun => 1,
      force  => 0,
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_force { return shift->{force}; }
  sub get_dryrun { return shift->{dryrun}; }
  sub get_cache { return 1; }
  sub fetch_sqs { return shift->{sqs}; }
  sub log_info { return; }

  sub common_args {
    my ( $self, @keys ) = @_;

    return @{$self}{@keys};
  }

  sub log_warn {
    my ( $self, $format, @args ) = @_;

    push @{ $self->{warnings} }, sprintf $format, @args;

    return;
  }

  sub inc_required_resources {
    my ( $self, @args ) = @_;

    push @{ $self->{required} }, \@args;

    return;
  }

  sub inc_existing_resources { return; }
}

my $main_arn = 'arn:aws:sqs:us-east-1:123456789012:main';
my $dlq_arn  = "$main_arn-dlq";

subtest 'explicit attributes and force gate' => sub {
  my $queue = { name => 'main', url => 'url:stale', arn => 'arn:stale', delay_seconds => 0 };
  my $live  = { main => { QueueArn => $main_arn, DelaySeconds => '10', MessageRetentionPeriod => '999' } };
  my $builder = Local::Builder->new( { queue => $queue }, $live );
  my $sqs = $builder->fetch_sqs;

  $builder->build_queue;

  is_deeply $sqs->{reads}, ['main'], 'live name resolved despite cache';
  is $queue->{url}, 'url:main', 'stale URL replaced';
  is $queue->{arn}, $main_arn, 'live ARN recorded';
  is_deeply $sqs->{writes}, [], 'plan performs no writes';
  is_deeply $builder->{required}, [['queue:attributes', 'main']], 'attribute update planned';
  like join(' ', @{ $builder->{warnings} }), qr/DelaySeconds.*10.*0.*--force/sm, 'plan reports current and requested values';

  $builder->{dryrun} = 0;
  eval { $builder->build_queue; };
  like $EVAL_ERROR, qr/--force/sm, 'existing change requires force';
  is_deeply $sqs->{writes}, [], 'no writes without force';

  $builder->{force} = 1;
  $builder->build_queue;
  is_deeply $sqs->{writes}, [[ update => 'main', { DelaySeconds => '0' } ]], 'update only explicitly configured changed attribute';
  is $live->{main}->{MessageRetentionPeriod}, '999', 'unconfigured attribute preserved';

  $builder->{force} = 0;
  $builder->build_queue;
  is scalar @{ $sqs->{writes} }, 1, 'matching apply does not need force or write again';
};

subtest 'attach new DLQ to existing queue' => sub {
  my $queue = { name => 'main', max_receive_count => 5 };
  my $live  = { main => { QueueArn => $main_arn } };
  my $builder = Local::Builder->new( { queue => $queue }, $live );
  my $sqs = $builder->fetch_sqs;

  $builder->build_queue;
  is $builder->get_config->{dlq}->{arn}, $dlq_arn, 'plan predicts ARN for missing DLQ';
  is_deeply $sqs->{writes}, [], 'plan does not create DLQ';

  $builder->{dryrun} = 0;
  eval { $builder->build_queue; };
  like $EVAL_ERROR, qr/--force/sm, 'attaching DLQ requires force';
  is_deeply $sqs->{writes}, [], 'force checked before creating missing DLQ';

  $builder->{force} = 1;
  $builder->build_queue;

  is_deeply [map { [ @{$_}[0,1] ] } @{ $sqs->{writes} }],
    [[create => 'main-dlq'], [update => 'main']], 'DLQ created before redrive policy update';
  is_deeply decode_json( $sqs->{writes}->[1]->[2]->{RedrivePolicy} ),
    { deadLetterTargetArn => $dlq_arn, maxReceiveCount => '5' }, 'correct attached redrive policy';
  ok !exists $builder->get_config->{dlq}->{visibility_timeout}, 'creation defaults not saved as desired attributes';
  ok !exists $queue->{message_retention_period}, 'main attributes not defaulted on reuse';

  $builder->{force} = 0;
  $builder->build_queue;
  is scalar @{ $sqs->{writes} }, 2, 'repeat apply is read-only when converged';
};

subtest 'existing DLQ attributes and redrive comparison' => sub {
  my $queue = { name => 'main', max_receive_count => 5 };
  my $dlq = { name => 'main-dlq', visibility_timeout => 90 };
  my $live = {
    main => { QueueArn => $main_arn, RedrivePolicy => encode_json({ maxReceiveCount => 5, deadLetterTargetArn => $dlq_arn }) },
    'main-dlq' => { QueueArn => $dlq_arn, VisibilityTimeout => '30', DelaySeconds => '9' },
  };
  my $builder = Local::Builder->new( { queue => $queue, dlq => $dlq }, $live );
  my $sqs = $builder->fetch_sqs;

  $builder->{dryrun} = 0;
  eval { $builder->build_queue; };
  like $EVAL_ERROR, qr/--force/sm, 'DLQ updates also gated';
  is_deeply $sqs->{writes}, [], 'no partial changes';

  $builder->{force} = 1;
  $builder->build_queue;
  is_deeply $sqs->{writes}, [[update => 'main-dlq', { VisibilityTimeout => '90' }]],
    'equivalent redrive policy ignores JSON order and numeric representation';

  $queue->{max_receive_count} = 7;
  $builder->build_queue;
  is_deeply decode_json( $live->{main}->{RedrivePolicy} ),
    { deadLetterTargetArn => $dlq_arn, maxReceiveCount => '7' }, 'changed retry count reconciled';

  delete $queue->{max_receive_count};
  $dlq->{visibility_timeout} = 120;
  $builder->{force} = 0;
  $builder->build_queue;
  is scalar @{ $sqs->{writes} }, 2, 'omitting count does not detach, modify or delete DLQ';
  is scalar( $builder->add_queue_policy ), 1, 'inactive DLQ not granted new role permissions';

  $queue->{max_receive_count} = 7;
  $live->{main}->{RedrivePolicy} = 'invalid JSON';
  $builder->{force} = 1;
  eval { $builder->build_queue; };
  like $EVAL_ERROR, qr/invalid live RedrivePolicy/sm, 'invalid live redrive rejected';
  is scalar @{ $sqs->{writes} }, 2, 'no writes after invalid redrive response';
};

subtest 'change configured DLQ target' => sub {
  my $queue = { name => 'main', max_receive_count => 5 };
  my $dlq   = { name => 'replacement' };
  my $replacement = 'arn:aws:sqs:us-east-1:123456789012:replacement';
  my $live = {
    main => { QueueArn => $main_arn, RedrivePolicy => encode_json({ deadLetterTargetArn => $dlq_arn, maxReceiveCount => 5 }) },
    'main-dlq' => { QueueArn => $dlq_arn },
    replacement => { QueueArn => $replacement },
  };
  my $builder = Local::Builder->new( { queue => $queue, dlq => $dlq }, $live );
  my $sqs = $builder->fetch_sqs;

  $builder->{dryrun} = 0;
  $builder->{force}  = 1;
  $builder->build_queue;

  is scalar @{ $sqs->{writes} }, 1, 'only main queue updated';
  is_deeply decode_json( $live->{main}->{RedrivePolicy} ),
    { deadLetterTargetArn => $replacement, maxReceiveCount => '5' }, 'new redrive target selected';
  ok exists $live->{'main-dlq'}, 'old DLQ retained';
};

subtest 'new queues and errors' => sub {
  my $queue = { name => 'main', max_receive_count => 0, visibility_timeout => 60 };
  my $builder = Local::Builder->new( { queue => $queue }, {} );
  my $sqs = $builder->fetch_sqs;

  $builder->build_queue;
  is $queue->{arn}, $main_arn, 'plan predicts missing main ARN for IAM policy';
  is scalar( $builder->add_queue_policy ), 2, 'plan can generate queue and DLQ policy';
  is_deeply $sqs->{writes}, [], 'no creation during plan';

  $builder->{dryrun} = 0;
  $builder->build_queue;

  is_deeply [map { [ @{$_}[0,1] ] } @{ $sqs->{writes} }],
    [[create => 'main-dlq'], [create => 'main']], 'creation does not require force';
  is $sqs->{writes}->[1]->[2]->{VisibilityTimeout}, '60', 'explicit creation attribute preserved';
  is $sqs->{writes}->[1]->[2]->{DelaySeconds}, '0', 'default applied for creation only';
  is_deeply decode_json( $sqs->{writes}->[1]->[2]->{RedrivePolicy} ),
    { deadLetterTargetArn => $dlq_arn, maxReceiveCount => '5' }, 'existing default retry count retained';

  ok !exists $queue->{delay_seconds}, 'creation default not written to configuration';

  $builder->{force} = 1;
  $sqs->{fail_read} = 1;
  eval { $builder->build_queue; };
  like $EVAL_ERROR, qr/lookup failure/sm, 'lookup failure stops apply';
  is scalar @{ $sqs->{writes} }, 2, 'no writes following failed reads';

  $sqs->{fail_read} = 0;
  $queue->{visibility_timeout} = 99;
  $sqs->{fail_write} = 1;
  eval { $builder->build_queue; };
  like $EVAL_ERROR, qr/write failure/sm, 'write failure propagated';
};

subtest 'ownership tags on creation only' => sub {
  my $builder = Local::Builder->new( { queue => { name => 'main', max_receive_count => 3 } }, {} );
  $builder->{dryrun} = 0;
  $builder->build_queue;

  my $sqs = $builder->fetch_sqs;
  is_deeply $sqs->{tags}, {
    main => { CreatedBy => 'App::FargateStack:example' },
    'main-dlq' => { CreatedBy => 'App::FargateStack:example' },
  }, 'main and DLQ tagged at creation';

  $sqs->{tags} = {};
  $builder->build_queue;
  is_deeply $sqs->{tags}, {}, 'already existing queues not tagged';
};

done_testing;

1;
