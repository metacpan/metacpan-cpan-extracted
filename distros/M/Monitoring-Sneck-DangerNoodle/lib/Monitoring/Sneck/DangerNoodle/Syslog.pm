package Monitoring::Sneck::DangerNoodle::Syslog;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use Sys::Syslog ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Syslog - syslog under more than one ident from one process

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Syslog;

    Monitoring::Sneck::DangerNoodle::Syslog::send_line( 'dangernoodle', 'daemon', 'notice', 'listening' );

=head1 DESCRIPTION

L<Sys::Syslog> keeps one ident per process, while the audit log goes
out as C<syslog_audit_ident> and the other logs as C<syslog_ident>.
This switches between them as needed, reconnecting only when the ident
or facility changes.

=head1 FUNCTIONS

=head2 send_line

Sends one line to syslog. Never dies, as logging must not stop the work
it records.

- ident :: The ident, such as C<dangernoodle_audit>.

- facility :: The facility, such as C<daemon>.

- priority :: One of debug, info, notice, warning, err, crit, alert, or
emerg. Anything else is sent as info.

- line :: The message.

    Monitoring::Sneck::DangerNoodle::Syslog::send_line( 'dangernoodle_audit', 'daemon', 'info', '{"event":"job.create"}' );

=cut

# Priorities send_line takes.
our %PRIORITIES = map { $_ => 1 } qw(debug info notice warning err crit alert emerg);

# The pid, ident, and facility syslog was last opened with.
my %opened;

sub send_line {
	my ( $ident, $facility, $priority, $line ) = @_;

	eval {
		# Reopening reconnects, as Sys::Syslog keeps ndelay once given, which
		# is cheap on the local socket and only happens when the ident changes.
		if (   !defined( $opened{pid} )
			|| $opened{pid} != $PID
			|| $opened{ident} ne $ident
			|| $opened{facility} ne $facility )
		{
			Sys::Syslog::openlog( $ident, 'pid,ndelay', $facility );
			%opened = ( pid => $PID, ident => $ident, facility => $facility );
		}
		my $syslog_priority = 'info';
		if ( $PRIORITIES{$priority} ) {
			$syslog_priority = $priority;
		}
		Sys::Syslog::syslog( $syslog_priority, '%s', $line );
	};

	return;
} ## end sub send_line

1;
