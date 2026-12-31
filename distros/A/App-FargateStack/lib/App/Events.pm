package App::Events;

use strict;
use warnings;

use Amazon::API::EventBridge;
use App::FargateStack::Constants;
use Carp;
use English qw(-no_match_vars);
use JSON;
use List::Util qw(none any);

use Role::Tiny::With;
with 'App::AWS';
with 'App::AWS::Native';

use parent qw(App::Command);

__PACKAGE__->follow_best_practice();
__PACKAGE__->mk_accessors(qw(event_bus_name unlink));

use Readonly;

Readonly::Scalar our $DEFAULT_EVENT_BUS_NAME => 'default';

########################################################################
sub new {
########################################################################
  my ( $class, @args ) = @_;

  my $self = $class->SUPER::new(@args);

  if ( !$self->get_event_bus_name ) {
    $self->set_event_bus_name($DEFAULT_EVENT_BUS_NAME);
  }

  return $self;
}

########################################################################
sub _api_class { return 'Amazon::API::EventBridge'; }
########################################################################

########################################################################
sub _validate_response {
########################################################################
  my ( $self, $operation, $response ) = @_;

  if ( $operation eq 'PutTargets' || $operation eq 'RemoveTargets' ) {
    croak sprintf '%s failed: %s', $operation, encode_json( $response->{FailedEntries} // [] )
      if $response->{FailedEntryCount};
  }

  return;
}

########################################################################
sub describe_rule {
########################################################################
  my ( $self, $rule_name, $query ) = @_;

  return $self->_request( 'DescribeRule', { Name => $rule_name, EventBusName => $self->get_event_bus_name }, $query );
}

########################################################################
sub remove_targets {
########################################################################
  my ( $self, $rule_name, $id ) = @_;

  return $self->_request( 'RemoveTargets', { Rule => $rule_name, Ids => [$id], EventBusName => $self->get_event_bus_name }, );
}

########################################################################
sub list_targets_by_rule {
########################################################################
  my ( $self, $rule_name, $query ) = @_;

  return $self->_request( 'ListTargetsByRule', { Rule => $rule_name, EventBusName => $self->get_event_bus_name }, $query, );
}

########################################################################
sub list_event_buses {
########################################################################
  my ($self) = @_;

  return $self->_request( 'ListEventBuses', {}, 'EventBuses' );
}

########################################################################
#  0 => does not exist
#  1 => exists and schedule has not changed
# -1 => exists and schedule has changed
########################################################################
sub rule_exists {
########################################################################
  my ( $self, $rule_name, $schedule ) = @_;

  my $rules = $self->_request( 'ListRules', { NamePrefix => $rule_name, EventBusName => $self->get_event_bus_name }, 'Rules', );

  $self->check_result( message => 'ERROR: could not list rules for [%s]', $rule_name );

  my ($rule) = grep { $_->{Name} eq $rule_name } @{ $rules // [] };

  return $FALSE
    if !$rule;

  return 1
    if !defined $schedule;

  return $schedule eq ( $rule->{ScheduleExpression} // q{} ) ? 1 : -1;
}

########################################################################
sub enable_rule {
########################################################################
  my ( $self, $rule_name ) = @_;

  return $self->_request( 'EnableRule', { Name => $rule_name, EventBusName => $self->get_event_bus_name } );
}

########################################################################
sub disable_rule {
########################################################################
  my ( $self, $rule_name ) = @_;

  return $self->_request( 'DisableRule', { Name => $rule_name, EventBusName => $self->get_event_bus_name } );
}

########################################################################
sub delete_rule {
########################################################################
  my ( $self, $rule_name ) = @_;

  return $self->_request( 'DeleteRule', { Name => $rule_name, EventBusName => $self->get_event_bus_name } );
}

########################################################################
sub put_rule {
########################################################################
  my ( $self, %args ) = @_;

  my ( $rule_name, $schedule, $state, $event_pattern ) = @args{qw(rule_name schedule state event_pattern)};

  $event_pattern = encode_json($event_pattern)
    if ref $event_pattern;

  return $self->_request(
    'PutRule',
    { Name         => $rule_name,
      EventBusName => $self->get_event_bus_name,
      defined $schedule      ? ( ScheduleExpression => $schedule )                       : (),
      defined $event_pattern ? ( EventPattern       => $event_pattern )                  : (),
      defined $state         ? ( State              => $state ? 'ENABLED' : 'DISABLED' ) : (),
    },
  );
}

########################################################################
sub target_exists {
########################################################################
  my ( $self, $rule_name, $id ) = @_;

  my $targets = $self->list_targets_by_rule( $rule_name, 'Targets' );

  $self->check_result(
    message => 'ERROR: could not list targets for %s',
    params  => [$rule_name],
    regexp  => qr/\bResourceNotFoundException\b/xsm,
  );

  $targets //= [];

  return $targets->[0]
    if !defined $id;

  my ($target) = grep { $_->{Id} eq $id } @{$targets};

  return $target;
}

########################################################################
sub put_targets {
########################################################################
  my ( $self, $rule, $targets ) = @_;

  return $self->_request( 'PutTargets', { Rule => $rule, Targets => $targets, EventBusName => $self->get_event_bus_name }, );
}

########################################################################
# Returns the expression to use, which may be a corrected form of the
# expression supplied, or false if it is not valid for an EventBridge
# rule. One-time at() expressions require EventBridge Scheduler.
########################################################################
sub validate_schedule {
########################################################################
  my ( $self, $schedule ) = @_;

  my ( $type, $args ) = ( ( $schedule // q{} ) =~ /\A(cron|rate)[(]([^)]+)[)]\z/xsm );

  return $FALSE
    if !$type;

  my %validators = (
    rate => sub {
      my ($args) = @_;

      my ( $value, $unit ) = $args =~ /\A\s*(\d+)\s+(minute|hour|day)s?\s*\z/xsm;

      return $FALSE
        if !$value || $value < 1;

      # AWS requires a singular unit for 1 and a plural unit otherwise.
      return sprintf 'rate(%d %s%s)', $value, $unit, $value == 1 ? q{} : q{s};
    },
    cron => sub {
      my ($args) = @_;

      my @cron = split q{ }, $args;

      return $FALSE
        if 6 != @cron;

      my ( $min, $hour, $dom, $month, $dow, $year ) = @cron;

      # AWS requires a '?' in exactly one of dom and dow, but allow the
      # conventional '*' in our config
      if ( $dom ne q{?} && $dow eq q{*} ) {
        $dow = q{?};
      }
      elsif ( $dow ne q{?} && $dom eq q{*} ) {
        $dom = q{?};
      }

      return $FALSE
        if 1 != grep { $_ eq q{?} } ( $dom, $dow );

      if ( _validate_min($min)
        && _validate_hour($hour)
        && _validate_day($dom)
        && _validate_month($month)
        && _validate_dow($dow)
        && _validate_year($year) ) {
        return sprintf 'cron(%s %s %s %s %s %s)', $min, $hour, $dom, $month, $dow, $year;
      }

      return $FALSE;
    },
  );

  return $validators{$type}->($args);
}

########################################################################
sub _validate_range {
########################################################################
  my ( $expr, $min, $max ) = @_;

  return $TRUE
    if $expr !~ /[\-]/xsm;

  return $FALSE
    if !$expr;

  # Handle simple range: "start-end"
  return $TRUE if $expr =~ /^(\d+)-(\d+)$/xsm && $1 >= $min && $2 <= $max && $1 <= $2;

  # Handle step: "*/n"
  return $TRUE if $expr =~ m{^\*/(\d+)$}xsm && $1 > 0;

  # Handle range with step: "m-n/x"
  return $TRUE
    if $expr =~ m{^(\d+)-(\d+)/(\d+)$}xsm
    && $1 >= $min
    && $2 <= $max
    && $1 <= $2
    && $3 > 0;

  return $FALSE;
}

########################################################################
sub _validate_min {
########################################################################
  my ($min) = @_;

  return $TRUE if $min eq q{*};

  if ( $min =~ /^\d+$/xsm ) {
    return $TRUE if $min >= 0 && $min <= 59;
    return $FALSE;
  }

  if ( $min =~ /,/xsm ) {
    foreach my $m ( split /,/xsm, $min ) {
      return $FALSE if $m !~ /^\d+$/xsm || $m < 0 || $m > 59;
    }
    return $TRUE;
  }

  return $TRUE if _validate_range( $min, 0, 59 );

  return $FALSE;
}

########################################################################
sub _validate_hour {
########################################################################
  my ($hour) = @_;

  return $TRUE if $hour eq q{*};

  if ( $hour =~ /^\d+$/xsm ) {
    return $TRUE if $hour >= 0 && $hour <= 23;
    return $FALSE;
  }

  if ( $hour =~ /,/xsm ) {
    foreach my $h ( split /,/xsm, $hour ) {
      return $FALSE if $h !~ /^\d+$/xsm || $h < 0 || $h > 23;
    }
    return $TRUE;
  }

  return $TRUE if _validate_range( $hour, 0, 23 );

  return $FALSE;
}

########################################################################
sub _validate_day {
########################################################################
  my ($day) = @_;

  return $TRUE if $day eq q{*};

  if ( $day =~ /^\d+$/xsm ) {
    return $TRUE if $day >= 1 && $day <= 31;
    return $FALSE;
  }

  if ( $day =~ /,/xsm ) {
    foreach my $d ( split /,/xsm, $day ) {
      return $FALSE if $d !~ /^\d+$/xsm || $d < 1 || $d > 31;
    }
    return $TRUE;
  }

  return $TRUE if _validate_range( $day, 1, 31 );

  return $FALSE;
}

########################################################################
sub _validate_month {
########################################################################
  my ($month) = @_;

  return $TRUE if $month eq q{*};

  my @valid_names = qw(JAN FEB MAR APR MAY JUN JUL AUG SEP OCT NOV DEC);
  my @valid_nums  = ( 1 .. 12 );

  return $TRUE if any { $month eq $_ } @valid_names, @valid_nums;

  if ( $month =~ /,/xsm ) {
    foreach my $m ( split /,/xsm, $month ) {
      return $FALSE if none { $m eq $_ } @valid_names, @valid_nums;
    }
    return $TRUE;
  }

  return $TRUE if _validate_range( $month, 1, 12 );

  return $FALSE;
}

########################################################################
sub _validate_year {
########################################################################
  my ($year) = @_;

  return $TRUE if $year eq q{*};

  my $this_year = (localtime)[5] + 1900;

  return $TRUE if $year =~ /^\d+$/xsm && $year >= $this_year;

  if ( $year =~ /,/xsm ) {
    foreach my $y ( split /,/xsm, $year ) {
      return $FALSE if $y !~ /^\d+$/xsm || $y < $this_year;
    }
    return $TRUE;
  }

  if ( $year =~ /^(\d+)-(\d+)$/xsm ) {
    my ( $start, $end ) = ( $1, $2 );
    return $TRUE if $start >= $this_year && $start <= $end;
  }

  return $FALSE;
}

########################################################################
sub _validate_dow {
########################################################################
  my ($day) = @_;

  return $TRUE if $day eq q{*};

  # allow numeric values 1..7 and short day names
  my @valid_names = qw(SUN MON TUE WED THU FRI SAT);
  my @valid_nums  = ( 1 .. 7 );

  # simple name or number
  return $TRUE if any { $day eq $_ } @valid_names, @valid_nums;

  # comma-separated values (e.g., "1,MON,3")
  if ( $day =~ /,/xsm ) {
    foreach my $d ( split /,/xsm, $day ) {
      return $FALSE if none { $d eq $_ } @valid_names, @valid_nums;
    }
    return $TRUE;
  }

  # numeric range
  return $TRUE if _validate_range( $day, 1, 7 );

  # named range (e.g., MON-FRI)
  return $TRUE if $day =~ /^(${\join '|', @valid_names})-(${\join '|', @valid_names})$/xsm;

  return $FALSE;
}

1;
