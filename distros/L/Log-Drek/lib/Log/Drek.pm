package Log::Drek;

use 5.010;
use strict;
use warnings;
use Carp           qw( croak );
use File::Basename qw( basename );
use Sys::Syslog    qw( closelog openlog syslog );

=head1 NAME

Log::Drek - One function for logging to syslog, with nothing really to set up.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Drek 'log_drek', { ident => 'exampled' };

    log_drek( 'info', 'started' );
    log_drek( 'err', 'could not read the config' );

    # with a number for telling what belongs together
    log_drek( 'info', 'request took 3 seconds', 42 );

    # under some other name, just for this one
    log_drek( 'info', 'worker started', undef, 'exampled-www' );

    # and have it all printed to STDERR as well
    Log::Drek::also_print(1);

=head1 DESCRIPTION

A plain function for daemons and the like to log by. There is no object, no
config, and nothing to open or close.

Logging never dies. If syslog can not be reached, the message is printed to
STDERR instead. It can be had printed there as well as logged, see
L</also_print>.

Created this as I got tired of copying this basically between everything I write.

=head1 IMPORTING

Nothing is exported by default. L</log_drek> is when asked for, and may be
followed by a hash ref of the below.

    - ident :: The name to log under when log_drek is not given one.
        Default :: the name of the program, from $0

    - facility :: The syslog facility to log as when log_drek is not given
          one. See FACILITIES.
        Default :: daemon

That is only for the package it is imported to, so modules used by the one
program can each have their own.

=cut

# the facilities there are to pick from. kern is not one, as only the kernel can
# log as it
my %facilities = map { $_ => 1 } (
	'auth',   'authpriv', 'console',  'cron',   'daemon', 'ftp',  'lpr',    'mail',
	'news',   'ntp',      'security', 'syslog', 'user',   'uucp', 'local0', 'local1',
	'local2', 'local3',   'local4',   'local5', 'local6', 'local7'
);

# levels by a name syslog does not know, by the one it does
my %level_aliases = (
	'error' => 'err',
	'warn'  => 'warning',
);

# the ident syslog was last opened under by log_drek, undef till the first message
my $opened_ident;

# if messages are printed to STDERR as well, set by also_print
my $also_print = 0;

# exports log_drek to what is using this, called by use. not Exporter as that has
# no way to have what is exported differ by who it is exported to
#
# args:
#   @wanted :: the names to export, of which log_drek is the only one there is.
#              the last may be a hash ref of options, ident and facility being
#              the ones there are
#
# returns:
#   nothing. dies on a name or option there is none of, a ident that is not a
#   non-empty string, or a facility there is none of
#
# example:
#   use Log::Drek 'log_drek', { ident => 'exampled' };
sub import {
	my ( $class, @wanted ) = @_;

	my %options;
	if ( @wanted && ref( $wanted[-1] ) eq 'HASH' ) {
		%options = %{ pop(@wanted) };
	}
	foreach my $option ( sort( keys(%options) ) ) {
		if ( $option ne 'ident' && $option ne 'facility' ) {
			croak( $class . ' has no option ' . $option );
		}
		if ( !defined( $options{$option} ) || ref( $options{$option} ) ne '' || $options{$option} eq '' ) {
			croak( 'The ' . $option . ' for ' . $class . ' has to be a non-empty string' );
		}
	}
	if ( defined( $options{facility} ) && !$facilities{ $options{facility} } ) {
		croak( 'The facility for ' . $class . ', "' . $options{facility} . '", is not one there is' );
	}

	my $importer = caller;
	foreach my $name (@wanted) {
		if ( $name ne 'log_drek' ) {
			croak( $class . ' does not export ' . $name );
		}
		my $log_as = \&log_drek;
		if (%options) {
			$log_as = sub {
				my ( $level, $message, $tracking_int, $ident, $facility ) = @_;
				return log_drek(
					$level, $message, $tracking_int,
					$ident    // $options{ident},
					$facility // $options{facility}
				);
			};
		} ## end if (%options)
		no strict 'refs';    ## no critic (ProhibitNoStrict)
		*{ $importer . '::log_drek' } = $log_as;
	} ## end foreach my $name (@wanted)

	return;
} ## end sub import

=head1 FUNCTIONS

=head2 log_drek

Logs a message to syslog, along with the PID.

    log_drek( $level, $message, $tracking_int, $ident, $facility );

    - $level :: The syslog level... emerg, alert, crit, err,
          warning, notice, info, or debug. error is taken for
          err and warn for warning. One there is none of is logged as
          info.
        Default :: info

    - $message :: What to log. A newline at the end is removed.
        Default :: a empty string

    - $tracking_int :: Optional. Put ahead of the message as
          $tracking_int . ' : ' . $message, for finding everything logged for
          the one request or the like.

    - $ident :: Optional. The name to log under.
        Default :: the one given when importing it

    - $facility :: Optional. The syslog facility to log as, see FACILITIES.
          One there is none of is logged as daemon.
        Default :: the one given when importing it

Returns nothing.

The connection to syslog is kept open between messages. If something else in the
program uses L<Sys::Syslog> as well, that is noticed when it closes it or opens
it as some other facility, and it is opened again. If it opens it as the same
facility and leaves it so, messages may be logged under its name, there being no
way to tell.

=cut

sub log_drek {
	my ( $level, $message, $tracking_int, $ident, $facility ) = @_;

	$level    //= 'info';
	$message  //= '';
	$ident    //= basename($0);
	$facility //= 'daemon';

	$level = $level_aliases{ lc($level) } // $level;
	# a message is worth having whatever it is logged as
	if ( !$facilities{$facility} ) {
		$facility = 'daemon';
	}

	chomp($message);
	if ( defined($tracking_int) ) {
		$message = $tracking_int . ' : ' . $message;
	}

	# a caller may be part way through dealing with a error of its own, and a die
	# handler it has set is not for what is dealt with here
	local $@ = '';
	local $SIG{__DIE__} = 'DEFAULT';

	my $logged = eval {
		# there is only the one connection for the whole program. what facility it
		# is for is all that can be seen of it, and is empty once closed
		if (   !defined($opened_ident)
			|| $opened_ident ne $ident
			|| ( $Sys::Syslog::facility // '' ) ne $facility )
		{
			# neither takes with out a new connection, whoever opened this one
			closelog();
			openlog( $ident, 'cons,pid', $facility );
			$opened_ident = $ident;
		}

		# syslog dies if it does not know the level
		if ( !eval { syslog( $level, '%s', $message ); 1; } ) {
			syslog( 'info', '%s', $message );
			$level = 'info';
		}
		1;
	};
	if ( !$logged ) {
		$opened_ident = undef;
	}

	if ( $also_print || !$logged ) {
		# there is nowhere left to say that this failed, be STDERR closed or a pipe
		# nothing is reading any more, and a message may be of any characters
		local $SIG{PIPE} = 'IGNORE';
		no warnings qw( closed unopened utf8 );
		print STDERR $ident . ' ' . $level . ': ' . $message . "\n";
	}

	return;
} ## end sub log_drek

=head2 also_print

Sets if messages are printed to STDERR as well as logged, for the whole program
and from then on. They are not to begin with. It is for when someone is
watching, such as a daemon told to stay in the foreground.

    if ($foreground) {
        Log::Drek::also_print(1);
    }

    # exampled info: started

With nothing passed it changes nothing. Returns 1 if they are to be, else 0.

It is not exported, so call it by its full name.

=cut

sub also_print {
	my (@set_to) = @_;

	if (@set_to) {
		$also_print = $set_to[0] ? 1 : 0;
	}

	return $also_print;
}

=head1 FACILITIES

These are the ones there are to log as.

    auth authpriv console cron daemon ftp lpr mail news ntp security syslog
    user uucp local0 local1 local2 local3 local4 local5 local6 local7

A system may not have all of them. L<Sys::Syslog> uses the closest one it does
have for any it lacks.

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests at
L<https://github.com/LilithSec/Log-Drek/issues>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Log::Drek

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU General Public License, Version 2, June 1991, or (at your
  option) any later version.

=cut

1;    # End of Log::Drek
