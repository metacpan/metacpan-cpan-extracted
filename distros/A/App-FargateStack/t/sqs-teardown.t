#!/usr/bin/env perl

use strict;
use warnings;

use App::FargateStack::Builder;
use English qw(-no_match_vars);
use JSON;
use Storable qw(dclone);
use Test::More;

{
  package Local::QueueTeardown;

  use parent -norequire, 'App::FargateStack::Builder';

  sub new {
    my ($class) = @_;

    my $arn = 'arn:aws:sqs:us-east-1:123456789012:main';
    my $dlq_arn = 'arn:aws:sqs:us-east-1:123456789012:dead';
    my $attributes = {
      ApproximateNumberOfMessages           => '0',
      ApproximateNumberOfMessagesDelayed    => '0',
      ApproximateNumberOfMessagesNotVisible  => '0',
    };

    return bless {
      config => {
        app => { name => 'example' },
        account => '123456789012',
        region  => 'us-east-1',
        tasks   => {},
        queue   => { name => 'main', max_receive_count => 3, retain => 0 },
        dlq     => { name => 'dead', arn => $dlq_arn, url => 'dead' },
      },
      queues => {
        main => {
          %{$attributes},
          QueueArn => $arn,
          RedrivePolicy => JSON::encode_json( { deadLetterTargetArn => $dlq_arn } ),
        },
        dead => { %{$attributes}, QueueArn => $dlq_arn },
      },
      tags => { map { $_ => { CreatedBy => 'App::FargateStack:example' } } qw(main dead) },
      sources => { dead => { queueUrls => ['main'] } },
      deletes => [],
      waits   => 0,
      reads   => 0,
    }, $class;
  }

  sub get_config { return shift->{config}; }
  sub get_dryrun { return shift->{dryrun}; }
  sub fetch_sqs { return shift; }
  sub log_info { return; }
  sub log_warn { return; }
  sub check_result { return 1; }

  sub queue_exists {
    my ( $self, $name ) = @_;

    $self->{reads}++;

    return exists $self->{queues}->{$name} ? $name : undef;
  }

  sub get_queue_attributes {
    my ( $self, %args ) = @_;

    return $self->{queues}->{ $args{queue_url} };
  }

  sub list_queue_tags {
    my ( $self, $name ) = @_;

    die 'tag lookup denied'
      if $self->{fail_tags};

    return $self->{tags}->{$name};
  }

  sub list_dead_letter_source_queues {
    my ( $self, $name ) = @_;

    return $self->{sources}->{$name} // {};
  }

  sub _queue_teardown_wait {
    my ($self) = @_;

    $self->{waits}++;

    $self->{on_wait}->($self)
      if $self->{on_wait};

    return;
  }

  sub delete_queue {
    my ( $self, $name ) = @_;

    die 'delete failed'
      if ( $self->{fail_delete} // q{} ) eq $name;

    push @{ $self->{deletes} }, $name;
    delete $self->{queues}->{$name};

    return {};
  }
}

########################################################################
sub teardown {
########################################################################
  my ($builder) = @_;

  local $App::FargateStack::Builder::TEARDOWN_REPORT = {};
  $builder->_teardown_inventory;
  $builder->_delete_queues(0);

  return $App::FargateStack::Builder::TEARDOWN_REPORT;
}

subtest 'default retention and dry run' => sub {
  my $builder = Local::QueueTeardown->new;
  delete $builder->{config}->{queue}->{retain};

  my $report = teardown($builder);
  is $report->{'SQS queue'}->{main}->{Status}, 'Retained', 'queue retained by default';
  is $report->{'SQS dead-letter queue'}->{dead}->{Status}, 'Retained', 'DLQ retained by default';
  is $builder->{reads}, 0, 'no discovery for retained queues';

  $builder->{config}->{queue}->{retain} = 0;
  $builder->{dryrun} = 1;
  my $before = dclone $builder->{config};
  $report = teardown($builder);
  is $report->{'SQS queue'}->{main}->{Status}, 'Proposed', 'conditional deletion proposed';
  is $report->{'SQS dead-letter queue'}->{dead}->{Status}, 'Proposed', 'DLQ proposed';
  is_deeply $builder->{deletes}, [], 'no deletion';
  is $builder->{waits}, 0, 'dry run does not wait';
  is_deeply $builder->{config}, $before, 'config unchanged';
};

subtest 'owned empty pair' => sub {
  my $builder = Local::QueueTeardown->new;
  my $report = teardown($builder);

  is_deeply $builder->{deletes}, [qw(main dead)], 'main before DLQ';
  is $builder->{waits}, 3, 'four samples over three minutes';
  is $report->{'SQS queue'}->{main}->{Status}, 'Removed', 'main recorded';
  is $report->{'SQS dead-letter queue'}->{dead}->{Status}, 'Removed', 'DLQ recorded';
  ok !exists $builder->{config}->{dlq}->{url}, 'cached URL removed';
};

subtest 'retain entire group when not safe' => sub {
  foreach my $case (
    [ 'external DLQ', sub { delete $_[0]->{tags}->{dead}; } ],
    [ 'different region', sub { $_[0]->{queues}->{dead}->{QueueArn} =~ s/us-east-1/us-west-2/; } ],
    [ 'denied tag lookup', sub { $_[0]->{fail_tags} = 1; } ],
    [ 'visible messages', sub { $_[0]->{queues}->{dead}->{ApproximateNumberOfMessages} = 1; } ],
    [ 'delayed messages', sub { $_[0]->{queues}->{main}->{ApproximateNumberOfMessagesDelayed} = 1; } ],
    [ 'in-flight messages', sub { $_[0]->{queues}->{dead}->{ApproximateNumberOfMessagesNotVisible} = 1; } ],
    [ 'missing count', sub { delete $_[0]->{queues}->{main}->{ApproximateNumberOfMessages}; } ],
    [ 'other source', sub { push @{ $_[0]->{sources}->{dead}->{queueUrls} }, 'other'; } ],
    [ 'main is DLQ', sub { $_[0]->{sources}->{main} = { queueUrls => ['other'] }; } ],
    [ 'paginated sources', sub { $_[0]->{sources}->{dead}->{NextToken} = 'more'; } ],
    [ 'different redrive target', sub { $_[0]->{queues}->{main}->{RedrivePolicy} = '{"deadLetterTargetArn":"other"}'; } ],
    [ 'independent retention', sub { $_[0]->{config}->{dlq}->{retain} = 0; } ],
    [ 'messages arrive while waiting', sub { $_[0]->{on_wait} = sub { $_[0]->{queues}->{dead}->{ApproximateNumberOfMessages} = 1; }; } ],
  ) {
    my ( $name, $change ) = @{$case};
    my $builder = Local::QueueTeardown->new;
    $change->($builder);

    my $report = teardown($builder);

    is_deeply $builder->{deletes}, [], "$name: no deletes";
    is $report->{'SQS queue'}->{main}->{Status}, 'Retained', "$name: main retained";
    is $report->{'SQS dead-letter queue'}->{dead}->{Status}, 'Retained', "$name: DLQ retained";
  }
};

subtest 'single queue and missing queue' => sub {
  my $builder = Local::QueueTeardown->new;
  delete $builder->{config}->{queue}->{max_receive_count};
  delete $builder->{config}->{dlq};
  delete $builder->{queues}->{main}->{RedrivePolicy};
  my $report = teardown($builder);
  is_deeply $builder->{deletes}, ['main'], 'standalone queue deleted';
  is $report->{'SQS queue'}->{main}->{Status}, 'Removed', 'standalone outcome';

  $builder->{deletes} = [];
  $builder->{waits} = 0;
  $report = teardown($builder);
  is_deeply $builder->{deletes}, [], 'missing queue not deleted';
  is $builder->{waits}, 0, 'missing queue does not wait';
  is $report->{'SQS queue'}->{main}->{Status}, 'Absent', 'missing queue outcome';
};

subtest 'partial failure and retry' => sub {
  my $builder = Local::QueueTeardown->new;
  $builder->{fail_delete} = 'main';

  eval { teardown($builder); };
  like $EVAL_ERROR, qr/delete[ ]failed/xsm, 'main deletion failure propagates';
  is_deeply $builder->{deletes}, [], 'DLQ not deleted after main failure';

  $builder->{fail_delete} = 'dead';
  eval { teardown($builder); };
  like $EVAL_ERROR, qr/delete[ ]failed/xsm, 'DLQ deletion failure propagates';
  is_deeply $builder->{deletes}, ['main'], 'main deletion recorded';

  delete $builder->{fail_delete};
  delete $builder->{sources}->{dead};
  my $report = teardown($builder);
  is_deeply $builder->{deletes}, [qw(main dead)], 'remaining DLQ deleted on retry';
  is $report->{'SQS queue'}->{main}->{Status}, 'Absent', 'main absent';
  is $report->{'SQS dead-letter queue'}->{dead}->{Status}, 'Removed', 'DLQ removed';
};

done_testing;

1;
