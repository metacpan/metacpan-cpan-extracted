use strict;
use warnings;

package App::Logger;

use Role::Tiny;

use Log::Log4perl;
use Log::Log4perl::Level;

use Readonly;
# log4perl
Readonly::Hash our %LOG_LEVELS => (
  trace => $TRACE,
  debug => $DEBUG,
  warn  => $WARN,
  info  => $INFO,
  error => $ERROR,
);

use parent qw(Class::Accessor::Fast);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(_logger log_level));

########################################################################
sub set_logger {
########################################################################
  my ( $self, $logger ) = @_;

  $self->set__logger($logger);

  return $logger;
}

########################################################################
sub get_logger {
########################################################################
  my ($self) = @_;

  my $logger = $self->get__logger;

  if ( !$logger ) {
    if ( !Log::Log4perl->initialized ) {
      my $log_level = $self->get_log_level // 'info';
      $log_level = $LOG_LEVELS{ lc $log_level } // $INFO;

      my $log4perl_conf = eval { $self->get_log4perl_conf };

      if ($log4perl_conf) {
        Log::Log4perl->initialize( \$log4perl_conf );
      }
      else {
        Log::Log4perl->easy_init($log_level);
      }
    }

    $logger = Log::Log4perl->get_logger;

    $self->set_logger($logger);
  }

  return $logger;
}

package App::Command;

use Role::Tiny::With;

with 'App::Logger';
with 'App::BenchmarkRole';

use parent qw(Class::Accessor::Fast);

__PACKAGE__->follow_best_practice;
__PACKAGE__->mk_accessors(qw(last_command error error_code last_result));

########################################################################
sub new {
########################################################################
  my ( $class, @args ) = @_;

  my $options = ref $args[0] ? $args[0] : {@args};

  if ( $options->{logger} ) {
    $options->{_logger} = delete $options->{logger};
  }

  return $class->SUPER::new($options);
}

1;
