package WWW::iDRAC::Power;

# ABSTRACT: Switching the server behind an iDRAC, and what it draws

use Moo;
use WWW::iDRAC::Error::Validation;
use WWW::iDRAC::Util qw( list_of number state_of );
use namespace::autoclean;

our $VERSION = '0.001';

sub area { 'power' }

with 'WWW::iDRAC::Role::Capability';


# what each method asks for, gently and with force
my %RESET = (
  on      => [ 'On',               'On' ],
  off     => [ 'GracefulShutdown', 'ForceOff' ],
  restart => [ 'GracefulRestart',  'ForceRestart' ],
  cycle   => [ 'PowerCycle',       'PowerCycle' ]
);

sub state {
  my ( $self ) = @_;
  return state_of( $self->resource( Systems => 'state' )->{PowerState} );
}


sub reset_action {
  my ( $self, $method, $force ) = @_;
  my $doc = $self->resource( Systems => $method );
  return $self->reset_action_from( $method, $force, $doc );
}


sub reset_type {
  my ( $class, $method, $force ) = @_;
  return undef unless exists $RESET{$method};
  return $RESET{$method}[ $force ? 1 : 0 ];
}


sub reset_action_from {
  my ( $class, $method, $force, $doc ) = @_;
  my $type   = $class->reset_type( $method, $force );
  my $action = ref $doc->{Actions} eq 'HASH' ? $doc->{Actions}{'#ComputerSystem.Reset'} : undef;
  $class->unsupported( $method, 'the system offers no reset action' ) unless ref $action eq 'HASH' && defined $action->{target};
  my $allowed = $action->{'ResetType@Redfish.AllowableValues'};
  $class->unsupported( $method, 'reset type '.$type.' is not offered, only '.join( ', ', grep { defined } @$allowed ) )
    if ref $allowed eq 'ARRAY' && !grep { defined && $_ eq $type } @$allowed;
  return ( $action->{target}, $type );
}


sub _reset {
  my ( $self, $method, @args ) = @_;
  WWW::iDRAC::Error::Validation->throw(
    message => $method.' takes no positional arguments'
  ) if @args % 2;
  my %arg = @args;
  my @bad = grep { $_ ne 'force' } keys %arg;
  WWW::iDRAC::Error::Validation->throw(
    message => $method.' takes only \'force\', got '.join( ', ', sort @bad )
  ) if @bad;
  my ( $target, $type ) = $self->reset_action( $method, $arg{force} );
  $self->redfish->post( $target, { ResetType => $type } );
  return 1;
}

sub on      { my $self = shift; $self->_reset( on      => @_ ) }
sub off     { my $self = shift; $self->_reset( off     => @_ ) }
sub restart { my $self = shift; $self->_reset( restart => @_ ) }
sub cycle   { my $self = shift; $self->_reset( cycle   => @_ ) }


sub wait_for {
  my ( $self, $state, %arg ) = @_;
  WWW::iDRAC::Error::Validation->throw( message => 'wait_for waits for on or off' )
    unless defined $state && ( $state eq 'on' || $state eq 'off' );
  my $interval = $arg{interval} // 5;
  WWW::iDRAC::Error::Validation->throw( message => 'wait_for interval is a non-negative number of seconds' )
    unless defined $interval && !ref $interval && $interval =~ /\A-?[0-9]+\z/ && $interval >= 0;
  my $timeout = $arg{timeout} // 120;
  WWW::iDRAC::Error::Validation->throw( message => 'wait_for timeout is a non-negative number of seconds' )
    unless defined $timeout && !ref $timeout && $timeout =~ /\A-?[0-9]+\z/ && $timeout >= 0;
  my $deadline = time + $timeout;
  while (1) {
    return 1 if ( $self->state // '' ) eq $state;
    return 0 if time >= $deadline;
    sleep $interval if $interval;
  }
}


sub _power_document {
  my ( $self, $method ) = @_;
  return $self->linked_document( $self->resource( Chassis => $method ), Power => $method );
}

sub consumption {
  my ( $self ) = @_;
  return $self->consumption_from( $self->_power_document('consumption') );
}

sub consumption_from {
  my ( $class, $doc ) = @_;
  my ( $control ) = list_of( ref $doc eq 'HASH' ? $doc->{PowerControl} : undef );
  my $metrics = $control && ref $control->{PowerMetrics} eq 'HASH' ? $control->{PowerMetrics} : {};
  return {
    watts          => number( $control ? $control->{PowerConsumedWatts} : undef ),
    average_watts  => number( $metrics->{AverageConsumedWatts} ),
    min_watts      => number( $metrics->{MinConsumedWatts} ),
    max_watts      => number( $metrics->{MaxConsumedWatts} ),
    capacity_watts => number( $control ? $control->{PowerCapacityWatts} : undef )
  };
}


sub probe_state       { $_[0]->resource( Systems => 'state' ) }
sub probe_wait_for    { $_[0]->resource( Systems => 'wait_for' ) }
sub probe_on          { $_[0]->reset_action('on') }
sub probe_off         { $_[0]->reset_action('off') }
sub probe_restart     { $_[0]->reset_action('restart') }
sub probe_cycle       { $_[0]->reset_action('cycle') }
sub probe_consumption { $_[0]->_power_document('consumption') }


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Power - Switching the server behind an iDRAC, and what it draws

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $power = $idrac->power;

    $power->off;                                    # ask the operating system to shut down
    $power->off( force => 1 ) unless $power->wait_for( 'off', timeout => 300 );
    $power->on;

    print $power->consumption->{watts}, " W\n";

=head1 DESCRIPTION

The switching methods return as soon as the controller has accepted the
order; the server takes its time. L</wait_for> waits for the result.

Before an order is sent, the reset type it needs is checked against the ones
the controller offers. A type that is not offered is
L<WWW::iDRAC::Error::Unsupported> and nothing is sent.

=head2 state

C<on> or C<off>. While the server is on its way the controller may name a
state in between, which is returned in the same form, for example
C<powering_on>.

=head2 reset_action

    my ( $target, $type ) = $power->reset_action( off => $force );

Where a switching method sends its order and with which reset type, or
L<WWW::iDRAC::Error::Unsupported>.

=head2 reset_type

    my $type = WWW::iDRAC::Power->reset_type( 'off', 1 );

The reset type a switching method asks for, gently and with force, or
C<undef> for a method this class does not know.

=head2 reset_action_from

    my ( $target, $type ) = WWW::iDRAC::Power->reset_action_from( off => 0, $system_document );

The target and type behind L</reset_action>, without I/O: what a system
document of an iDRAC says about the named reset, or
L<WWW::iDRAC::Error::Unsupported>.

=head2 on

Turns the server on.

=head2 off

    $power->off;
    $power->off( force => 1 );

Asks the operating system to shut down. With C<force> the power is cut.

=head2 restart

    $power->restart;
    $power->restart( force => 1 );

Asks the operating system to restart. With C<force> the server is reset.

=head2 cycle

Power off and on again.

=head2 wait_for

    my $reached = $power->wait_for( 'off', timeout => 120, interval => 5 );

Asks for L</state> every C<interval> seconds until it is the wanted one.
True when it was reached, false when C<timeout> seconds have passed.

=head2 consumption

C<watts> the server draws now, C<average_watts>, C<min_watts> and
C<max_watts> over the interval the controller measures, and
C<capacity_watts>.

=head2 consumption_from

    my $consumption = WWW::iDRAC::Power->consumption_from($power_document);

The translation behind L</consumption>, without I/O.

=head2 probe_state

Reads the system resource that L</state> reads.

=head2 probe_wait_for

Reads the system resource that L</wait_for> reads.

=head2 probe_on

Checks that the system offers the reset action and the reset type that L</on> sends.

=head2 probe_off

Checks that the system offers the reset action and the gentle reset type that L</off> sends.

=head2 probe_restart

Checks that the system offers the reset action and the gentle reset type that L</restart> sends.

=head2 probe_cycle

Checks that the system offers the reset action and the reset type that L</cycle> sends.

=head2 probe_consumption

Reads the power document that L</consumption> reads.

What L<WWW::iDRAC::Role::Area/supports> asks. C<probe_off> and
C<probe_restart> answer for the gentle form.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
