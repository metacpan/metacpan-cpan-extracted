package POE::Wheel::ExtendedFollowTail;

use 5.010;
use strict;
use warnings;
use Carp         qw( croak );
use File::Glob   qw( bsd_glob );
use Scalar::Util qw( weaken );
use POE          qw( Wheel Wheel::FollowTail Driver::SysRW Filter::Line );
use parent -norequire, 'POE::Wheel';

=head1 NAME

POE::Wheel::ExtendedFollowTail - Follows a set of log files, globs and all, and can pick up where it left off.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use File::Slurp qw( read_file write_file );
    use JSON        qw( decode_json encode_json );
    use POE         qw( Wheel::ExtendedFollowTail );

    my $state_file = '/var/db/example/positions.json';
    my $save_every = 60;

    POE::Session->create(
        inline_states => {
            _start => sub {
                # no file means nothing has been saved yet, so this is the
                # first run
                my $positions = {};
                if ( -e $state_file ) {
                    $positions = decode_json( scalar( read_file($state_file) ) );
                }
                $_[HEAP]{tail} = POE::Wheel::ExtendedFollowTail->new(
                    # globs are rechecked as it runs, for new files and ones gone
                    Filename   => [ '/var/log/messages', '/jails/*/var/log/messages' ],
                    InputEvent => 'got_line',
                    # carry on from where the last run got to
                    Positions  => $positions,
                );
                # have ^C and kill run the stop state
                $_[KERNEL]->sig( INT  => 'stop' );
                $_[KERNEL]->sig( TERM => 'stop' );
                # run the save state once, $save_every seconds from now
                $_[KERNEL]->delay( save => $save_every );
            },
            got_line => sub {
                # $file is the one the line came from
                my ( $line, $wheel_id, $file ) = @_[ ARG0, ARG1, ARG2 ];
                print $file . ': ' . $line . "\n";
            },
            save => sub {
                write_file( $state_file, { atomic => 1 }, encode_json( $_[HEAP]{tail}->positions ) );
                # a delay only goes off the once, so set the next
                $_[KERNEL]->delay( save => $save_every );
            },
            stop => sub {
                # before the wheel goes, as it is what knows the positions
                write_file( $state_file, { atomic => 1 }, encode_json( $_[HEAP]{tail}->positions ) );
                delete( $_[HEAP]{tail} );
                # with no time given, this cancels the save still waiting
                $_[KERNEL]->delay('save');
                # tells POE the signal was dealt with, so it does not kill
                # the session over it
                $_[KERNEL]->sig_handled;
            },
        },
    );

    POE::Kernel->run;

=head1 DESCRIPTION

This is L<POE::Wheel::FollowTail> with the below added.

    - It says where each file has been read to, and when given that back
          carries on from there. See POSITIONS.

    - It follows a set of files instead of the one, and every event says
          which file it is for.

    - A file may be given as a glob. Globs are rechecked every so often, new
          files being picked up and ones that are gone let go of.

It is a wheel like any other... it belongs to the session that makes it, sends
its events there, and stops when it is let go of. As with any wheel, make it
and let go of it in the one session.

It is for logs, and so for files of lines. A line ends as it does for
L<POE::Filter::Line>, and comes with out its ending.

=head1 WHERE A FILE IS READ FROM

    - with a position, for the same file :: From the position.

    - with a position, for another file :: From the top. It was rotated or
          truncated since. A file is taken for another when its inode is not
          the one of the position, or it is shorter than the position.

    - with no position, when the wheel is made :: From the end, what is in it
          already being old.

    - with no position, found by a later recheck :: From the top, it being a
          file that was not there before, or from the end with a
          `RescanStart` of `end`.

    - one not a glob that is not there yet :: From the top, once it is.

A file truncated while it is being followed is read from the top as well. That
is told by it being shorter than it was, so if it is back to at least its old
length by the next look at it, C<PollInterval> being how often that is, it is
not noticed and the start of what is new is missed. Rotating by renaming the
file does not have that problem.

=head1 POSITIONS

A position is where a file has been read to. L</positions> returns them all
as a hash ref, and the C<Positions> of L</new> takes one. Nothing is read or
written for them, so keeping them is up to you, as under L</Saving them>.

    {
        '/var/log/messages' => { 'inode' => 48213, 'offset' => 90210 },
        '/var/log/maillog'  => { 'inode' => 48377, 'offset' => 1204 },
    }

A position is always the start of the first line that has not been handed
over yet, never part way in to one.

=head2 Saving them

The wheel never saves positions itself. There are three parts to doing so.

    - load :: Read what was saved last time and pass it to `new` as
          `Positions`. On the first run there is nothing, so pass `{}`.

    - save on a timer :: So that a crash only costs what came since the last
          save.

    - save on the way out :: So that a clean stop costs nothing.

The L</SYNOPSIS> does all three, using a JSON file.

C<delay>, C<sig>, and C<sig_handled> are all L<POE::Kernel>'s. The save still
waiting has to be cancelled in C<stop>, as it would otherwise keep the program
running till it went off, and then fail for want of a wheel.

The C<atomic> of L<File::Slurp> has it write a new file and move that over the
old one, so a crash part way through a save leaves the old one whole. Both
C<read_file> and C<write_file> die if they fail.

What to expect of it...

    - after a clean stop :: Nothing is missed or handed over twice.

    - after a crash :: The lines handed over since the last save are handed
          over again. Saving more often means fewer of them.

    - a file rotated while nothing is running :: What was written to the old
          one after it was last read is missed.

A line counts as read once the C<InputEvent> state for it returns. If that
state only queues lines to be worked on later, finish the queue before the last
save, or what is still in it is lost.

=head1 METHODS

=head2 new

Makes the wheel and starts following. Has to be called from with in a session.
Dies on a argument it does not know or can not use.

    - Filename :: The file to follow, or a array ref of them. One with any of
          `*`, `?`, `[`, or `{` in it is a glob, as `File::Glob::bsd_glob`
          has them. Directories a glob matches are skipped.

    - InputEvent :: The event for a line. See EVENTS.

    - ErrorEvent / ResetEvent / IdleEvent / FollowEvent / UnfollowEvent ::
          Optional. The events for the rest.

    - Positions :: Optional. Hash ref of the positions to carry on from. It is
          copied, and a entry of it that is not a position is ignored.

    - PollInterval :: Optional. Seconds between looking for more in a file.
        Default :: 1

    - RescanInterval :: Optional. Seconds between rechecks of the globs.
        Default :: 10

    - RescanStart :: Optional. Where a file with no position that is found by
          a recheck is read from, `top` or `end`. With `top`, a old file
          moved or linked to where a glob matches it is read in full. With `end`, what
          was written to a new one before the recheck is missed.
        Default :: top

    my $tail = POE::Wheel::ExtendedFollowTail->new(
        'Filename'    => '/var/log/*.log',
        'InputEvent'  => 'got_line',
        'RescanStart' => 'end',
    );

=cut

# a file name with any of these in it is a glob
my $GLOB_RE = qr/[*?\[{]/;

# where in a FollowTail the handle of the file it has open is, there being no
# method of it for that. it has none while its file is not there
my $HANDLE = POE::Wheel::FollowTail::SELF_HANDLE();

# the arguments new takes and what each may be... a sub returning true for a
# value that will do, and the words for one that will not
my $is_event  = [ sub { return defined( $_[0] ) && ref( $_[0] ) eq '' && $_[0] ne ''; }, 'the name of a event' ];
my $is_period = [
	sub { return defined( $_[0] ) && ref( $_[0] ) eq '' && $_[0] =~ /^[0-9]+(?:\.[0-9]+)?\z/ && $_[0] > 0; },
	'a number of seconds above zero'
];
my %arguments = (
	'Filename' => [
		sub {
			my @names = ref( $_[0] ) eq 'ARRAY' ? @{ $_[0] } : ( $_[0] );
			return @names && !grep { !defined($_) || ref($_) ne '' || $_ eq '' } @names;
		},
		'a file name or a non-empty array of them'
	],
	'InputEvent'     => $is_event,
	'ErrorEvent'     => $is_event,
	'ResetEvent'     => $is_event,
	'IdleEvent'      => $is_event,
	'FollowEvent'    => $is_event,
	'UnfollowEvent'  => $is_event,
	'Positions'      => [ sub { return ref( $_[0] ) eq 'HASH'; }, 'a hash ref' ],
	'PollInterval'   => $is_period,
	'RescanInterval' => $is_period,
	'RescanStart'    => [ sub { return defined( $_[0] ) && $_[0] =~ /^(?:top|end)\z/; }, 'top or end' ],
);

sub new {
	my ( $class, @arguments ) = @_;

	if ( @arguments % 2 ) {
		croak( $class . ' requires a even number of arguments' );
	}
	my %opts = @arguments;
	foreach my $name ( sort( keys(%opts) ) ) {
		if ( !defined( $arguments{$name} ) ) {
			croak( $class . ' does not take a ' . $name );
		}
		my ( $will_do, $says ) = @{ $arguments{$name} };
		if ( !$will_do->( $opts{$name} ) ) {
			croak( 'The ' . $name . ' of a ' . $class . ' has to be ' . $says );
		}
	}
	foreach my $name ( 'Filename', 'InputEvent' ) {
		if ( !defined( $opts{$name} ) ) {
			croak( $class . ' requires a ' . $name );
		}
	}

	my $self = bless(
		{
			'id'        => POE::Wheel::allocate_wheel_id(),
			'filenames' => [ ref( $opts{Filename} ) eq 'ARRAY' ? @{ $opts{Filename} } : ( $opts{Filename} ) ],
			'events'    => { map { $_ => $opts{$_} } grep { /Event\z/ } keys(%opts) },
			'poll'      => $opts{PollInterval}   // 1,
			'rescan'    => $opts{RescanInterval} // 10,
			'from_top'  => ( $opts{RescanStart} // 'top' ) eq 'top' ? 1 : 0,
			'positions' => {},
			# the files being followed, each a hash of the FollowTail wheel on
			# it and that wheel's filter, and the file each of those wheels is
			# on by the wheel's ID
			'following' => {},
			'file_of'   => {},
			# the states put on the session, by what they are for
			'states' => {},
		},
		$class
	);

	my $positions = $opts{Positions} // {};
	foreach my $file ( keys( %{$positions} ) ) {
		my $position = $positions->{$file};
		if ( ref($position) eq 'HASH'
			&& !grep { !defined( $position->{$_} ) || $position->{$_} !~ /^[0-9]+\z/ } ( 'inode', 'offset' ) )
		{
			$self->{positions}{$file} = { 'inode' => $position->{inode} + 0, 'offset' => $position->{offset} + 0 };
		}
	}

	$self->_define_states;
	$self->_scan(0);
	if ( grep { /$GLOB_RE/ } @{ $self->{filenames} } ) {
		$poe_kernel->delay( $self->{states}{rescan}, $self->{rescan} );
	}

	return $self;
} ## end sub new

=head2 ID

Returns the ID of the wheel, which comes with every event.

    my $wheel_id = $tail->ID;

=cut

sub ID {
	my ($self) = @_;

	return $self->{id};
}

=head2 event

Changes what events the wheel sends, by the names L</new> takes them by. undef
for any but C<InputEvent> stops that one being sent.

    $tail->event( 'InputEvent' => 'got_other_line', 'ResetEvent' => undef );

=cut

sub event {
	my ( $self, %events ) = @_;

	foreach my $name ( sort( keys(%events) ) ) {
		if ( $name !~ /Event\z/ || !defined( $arguments{$name} ) ) {
			croak( ref($self) . ' has no ' . $name );
		}
		if ( $name eq 'InputEvent' && !defined( $events{$name} ) ) {
			croak( ref($self) . ' requires a InputEvent' );
		}
		$self->{events}{$name} = $events{$name};
	}

	return;
} ## end sub event

=head2 files

Returns the files being followed as a sorted list, ones that are not there yet
among them.

    my @files = $tail->files;

=cut

sub files {
	my ($self) = @_;

	my @files = sort( keys( %{ $self->{following} } ) );

	return @files;
}

=head2 positions

Returns where each file has been read to as a hash ref, as under
L</POSITIONS>. It is yours to keep, the wheel not touching it again. The
position of a file that is neither being followed nor on disk any more is
dropped, and one the wheel was handed for a file that is on disk but is not one
of its own is returned as it was. See L</Saving them> for keeping them over a
restart.

    my $positions = $tail->positions;

=cut

sub positions {
	my ($self) = @_;

	foreach my $file ( keys( %{ $self->{following} } ) ) {
		$self->_note_position($file);
	}
	foreach my $file ( keys( %{ $self->{positions} } ) ) {
		if ( !defined( $self->{following}{$file} ) && !-e $file ) {
			delete( $self->{positions}{$file} );
		}
	}

	return { map { $_ => { %{ $self->{positions}{$_} } } } keys( %{ $self->{positions} } ) };
} ## end sub positions

=head1 EVENTS

The arguments of each, starting from ARG0. All end with the ID of the wheel and
the file, but for the one of C<FollowEvent> that has more to say. The ones
L<POE::Wheel::FollowTail> has as well are its own with the file added.

    - InputEvent :: The line, the wheel ID, and the file.

    - ErrorEvent :: The operation that failed, the number and the text of the
          error, the wheel ID, and the file.

    - ResetEvent :: The wheel ID and the file. The file was rotated or
          truncated, or is one that was not there and now is, and is about to
          be read from the top. What was left half written of the last line
          of the old one has been handed over by then.

    - IdleEvent :: The wheel ID and the file. There was nothing more to read.

    - FollowEvent :: The wheel ID, the file, and the offset it is being read
          from, undef for one being read from the end or that is not there.
          Sent for each file followed, before any line of it.

    - UnfollowEvent :: The wheel ID and the file. No glob matches the file any
          more and it has been let go of.

=cut

# puts the states the wheel runs by on the active session... input, error,
# reset, and idle, which the FollowTail wheels send to and which send on to the
# session's own events with this wheel's ID and the file, and rescan, the
# recheck of the globs. they are named for the class and the ID, as those of
# FollowTail are, and removed by DESTROY.
#
# the subs hold a weak reference, as the session holds them and a strong one
# would keep the wheel from ever being let go of. each takes a strong one for
# as long as it runs, the event it sends being free to let go of the wheel.
#
# args:
#   none
#
# returns:
#   nothing... the name of each state is put in $self->{states} by what it is
#   for
#
# example:
#   $self->_define_states;
#   # $self->{states}{input} is 'POE::Wheel::ExtendedFollowTail(3) -> input'
sub _define_states {
	my ($self) = @_;

	weaken( my $weak_self = $self );
	my %subs = (
		'input' => sub {
			my ( $line, $tail_id ) = @_[ ARG0, ARG1 ];
			my $wheel = $weak_self // return;
			$wheel->_send( 'InputEvent', $line, $wheel->{id}, $wheel->{file_of}{$tail_id} );
			return;
		},
		'error' => sub {
			my ( $operation, $error_number, $error_text, $tail_id ) = @_[ ARG0 .. ARG3 ];
			my $wheel = $weak_self // return;
			$wheel->_send( 'ErrorEvent', $operation, $error_number, $error_text, $wheel->{id},
				$wheel->{file_of}{$tail_id} );
			return;
		},
		'reset' => sub {
			my ($tail_id) = $_[ARG0];
			my $wheel     = $weak_self // return;
			my $file      = $wheel->{file_of}{$tail_id};
			$wheel->_hand_over_unfinished($file);
			$wheel->_send( 'ResetEvent', $wheel->{id}, $file );
			return;
		},
		'idle' => sub {
			my ($tail_id) = $_[ARG0];
			my $wheel = $weak_self // return;
			$wheel->_send( 'IdleEvent', $wheel->{id}, $wheel->{file_of}{$tail_id} );
			return;
		},
		'rescan' => sub {
			my $wheel = $weak_self // return;
			$wheel->_scan(1);
			# a line handed over by the scan may have had the session let go of
			# the wheel, but it is held here till this returns, and DESTROY then
			# clears the delay
			$poe_kernel->delay( $wheel->{states}{rescan}, $wheel->{rescan} );
			return;
		},
	);
	foreach my $what ( keys(%subs) ) {
		$self->{states}{$what} = ref($self) . '(' . $self->{id} . ') -> ' . $what;
		$poe_kernel->state( $self->{states}{$what}, $subs{$what} );
	}

	return;
} ## end sub _define_states

# sends one of the session's events, when it asked for it. it is called there
# and then and not queued, as FollowTail does, so lines come in order and what
# positions returns never counts one that has not been seen.
#
# args:
#   $name :: the event by the name new takes it by, such as 'InputEvent'
#   @args :: what the event is to be sent with, from ARG0 on
#
# returns:
#   nothing
#
# example:
#   $self->_send( 'ResetEvent', $self->{id}, '/var/log/messages' );
sub _send {
	my ( $self, $name, @args ) = @_;

	my $event = $self->{events}{$name};
	if ( defined($event) ) {
		$poe_kernel->call( $poe_kernel->get_active_session, $event, @args );
	}

	return;
} ## end sub _send

# works out what is to be followed as of now and sees to it, starting on what is
# new and letting go of what no glob matches any more. a file that was not given
# as a glob always is to be, there or not.
#
# one that is gone is only let go of once its FollowTail has closed it, which it
# does when it has read it to the end and found it gone. let go of sooner, what
# was last written to it would be missed, so it is left for the next recheck.
#
# args:
#   $is_rescan :: true for a recheck, false for the scan new does, which is what
#                 decides where a file with no position is read from
#
# returns:
#   nothing
#
# example:
#   $self->_scan(1);
sub _scan {
	my ( $self, $is_rescan ) = @_;

	my %wanted;
	foreach my $filename ( @{ $self->{filenames} } ) {
		foreach my $file ( $filename =~ /$GLOB_RE/ ? grep { !-d $_ } bsd_glob($filename) : ($filename) ) {
			$wanted{$file} = 1;
		}
	}

	foreach my $file ( sort( keys(%wanted) ) ) {
		if ( !defined( $self->{following}{$file} ) ) {
			$self->_follow( $file, $is_rescan );
		}
	}

	foreach my $file ( $self->files ) {
		if ( $wanted{$file} || defined( $self->{following}{$file}{tail}[$HANDLE] ) ) {
			next;
		}
		$self->_hand_over_unfinished($file);
		my $followed = delete( $self->{following}{$file} );
		delete( $self->{file_of}{ $followed->{tail}->ID } );
		$self->_send( 'UnfollowEvent', $self->{id}, $file );
	}

	return;
} ## end sub _scan

# starts following a file, from where WHERE A FILE IS READ FROM of the POD says.
# the FollowEvent is queued and not called, as the first of them are for a wheel
# new has not returned yet. FollowTail starts reading by a event of its own, made
# after it, so it still comes ahead of any line.
#
# args:
#   $file      :: the path of the file, which need not be there
#   $is_rescan :: true when it was found by a recheck
#
# returns:
#   nothing
#
# example:
#   $self->_follow( '/var/log/messages', 0 );
sub _follow {
	my ( $self, $file, $is_rescan ) = @_;

	# undef is for FollowTail to start as it does with out being told, from the
	# end, or from the top of one that is not there once it is
	my $offset;
	if ( -f $file ) {
		my ( $inode, $size ) = ( stat(_) )[ 1, 7 ];
		my $position = $self->{positions}{$file};
		if ( defined($position) ) {
			$offset = ( $inode == $position->{inode} && $size >= $position->{offset} ) ? $position->{offset} : 0;
		} elsif ( $is_rescan && $self->{from_top} ) {
			$offset = 0;
		}
	}

	if ( defined( $self->{events}{FollowEvent} ) ) {
		$poe_kernel->yield( $self->{events}{FollowEvent}, $self->{id}, $file, $offset );
	}

	# the filter is made here and not left to FollowTail, as it is what has the
	# half written lines and there is no asking the wheel for it
	my $filter = POE::Filter::Line->new;
	my $driver = POE::Wheel::ExtendedFollowTail::Driver->new;
	my $tail   = POE::Wheel::FollowTail->new(
		'Filename'     => $file,
		'Filter'       => $filter,
		'Driver'       => $driver,
		'PollInterval' => $self->{poll},
		'InputEvent'   => $self->{states}{input},
		'ErrorEvent'   => $self->{states}{error},
		'ResetEvent'   => $self->{states}{reset},
		'IdleEvent'    => $self->{states}{idle},
		defined($offset) ? ( 'Seek' => $offset ) : (),
	);
	$driver->watch_stat_of($tail);
	$self->{following}{$file} = { 'tail' => $tail, 'filter' => $filter };
	$self->{file_of}{ $tail->ID } = $file;

	# so that there is a position to tell a later file at the path from this one
	# by, should it be gone by the time positions is called
	$self->_note_position($file);

	return;
} ## end sub _follow

# hands over what has been read of a line whose end has not been, as a line. for
# when the file it is of is done with and the end is never coming. does nothing
# when there is none.
#
# args:
#   $file :: the path of the file, one being followed
#
# returns:
#   nothing
#
# example:
#   $self->_hand_over_unfinished('/var/log/messages');
sub _hand_over_unfinished {
	my ( $self, $file ) = @_;

	my $filter = $self->{following}{$file}{filter};
	if ( !defined( $filter->get_pending ) ) {
		return;
	}

	# the filter has no way to be told to let go of it, so it is given the end
	$filter->get_one_start( ["\n"] );
	foreach my $line ( @{ $filter->get_one } ) {
		$self->_send( 'InputEvent', $line, $self->{id}, $file );
	}

	return;
} ## end sub _hand_over_unfinished

# puts where a file has been read to in $self->{positions}. what has been read of
# a line whose end has not been is not counted, so that carrying on from there
# reads all of it. the inode is that of the file that is open, which part way
# through a rotation is not the one at the path. with none open, the last
# position it had is left.
#
# args:
#   $file :: the path of the file, one being followed
#
# returns:
#   nothing
#
# example:
#   $self->_note_position('/var/log/messages');
sub _note_position {
	my ( $self, $file ) = @_;

	my ( $tail, $filter ) = @{ $self->{following}{$file} }{ 'tail', 'filter' };
	my $handle = $tail->[$HANDLE];
	if ( !defined($handle) ) {
		return;
	}

	my $inode  = ( stat($handle) )[1];
	my $offset = $tail->tell;
	if ( !defined($inode) || !defined($offset) ) {
		return;
	}
	my $pending = $filter->get_pending;
	if ( defined($pending) ) {
		$offset -= length( join( '', @{$pending} ) );
	}
	# sysseek gives a zero as the string '0 but true'
	$self->{positions}{$file} = { 'inode' => $inode, 'offset' => $offset > 0 ? $offset + 0 : 0 };

	return;
} ## end sub _note_position

# stops everything... the FollowTail wheels first, as they send to the states
# removed here
sub DESTROY {
	my ($self) = @_;

	$self->{following} = {};
	if ( defined( $self->{states}{rescan} ) ) {
		$poe_kernel->delay( $self->{states}{rescan} );
	}
	foreach my $state ( values( %{ $self->{states} } ) ) {
		$poe_kernel->state($state);
	}
	POE::Wheel::free_wheel_id( $self->{id} );

	return;
} ## end sub DESTROY

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests at
L<https://github.com/LilithSec/POE-Wheel-ExtendedFollowTail/issues>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc POE::Wheel::ExtendedFollowTail

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU General Public License, Version 2, June 1991, or (at your
  option) any later version.

=cut

# the driver each FollowTail reads by. it reads as POE::Driver::SysRW does, and
# also keeps up the last stat FollowTail has of the file, which is what a new one
# is compared to at the end of the file to tell if it was rotated or truncated.
# a read always comes just ahead of that, so each does the below to it.
#
#   - the number of hard links :: Replaced with something no number is different
#         from, so that making or removing a link to a log, as a backup may, is
#         not taken for a rotation. The inode, device, and size are compared as
#         well, and are what a real one changes.
#
#   - the size :: Replaced with how far has been read, when at the end and that
#         is more, so that it counts what was added since the last stat. A file
#         smaller than how far it has been read has been truncated.
package    # split so that PAUSE does not index it
	POE::Wheel::ExtendedFollowTail::Driver;

use Fcntl qw( SEEK_CUR );

my $any_number = bless( {}, 'POE::Wheel::ExtendedFollowTail::AnyNumber' );

# makes the driver
#
# args:
#   none
#
# returns:
#   the driver, a object with the below in it
#     driver    :: the POE::Driver::SysRW that does the reading
#     last_stat :: the array ref a FollowTail has its last stat in, or undef till
#                  watch_stat_of has been called
#
# example:
#   my $driver = POE::Wheel::ExtendedFollowTail::Driver->new;
sub new {
	return bless( { 'driver' => POE::Driver::SysRW->new, 'last_stat' => undef } );
}

# tells it what FollowTail it is the driver of, which can not be done by new as
# the driver has to be made first. only the array of the stat is held, which
# FollowTail changes in place, so neither keeps the other from being let go of.
#
# args:
#   $tail :: the POE::Wheel::FollowTail that was made with this driver
#
# returns:
#   nothing
#
# example:
#   $driver->watch_stat_of($tail);
sub watch_stat_of {
	my ( $self, $tail ) = @_;

	$self->{last_stat} = $tail->[ POE::Wheel::FollowTail::SELF_LAST_STAT() ];

	return;
}

# reads the next of a file and keeps up the last stat, as said above. called by
# FollowTail
#
# args:
#   $handle :: the file handle to read from
#
# returns:
#   as get of POE::Driver::SysRW does, a array ref of what was read, or undef at
#   the end of the file or on a error, $! being true for the latter
#
# example:
#   my $chunks = $driver->get($handle);
sub get {
	my ( $self, $handle ) = @_;

	my $chunks = $self->{driver}->get($handle);
	# FollowTail goes by what the read left in $!, which looking at the handle below
	# may change, so it is put back after. local does not do for that, $! coming out
	# of it as 0
	my $read_error = $! + 0;

	# not known yet when the read is one the new of FollowTail does
	my $last_stat = $self->{last_stat};
	if ( !defined($last_stat) ) {
		return $chunks;
	}

	# 3 is where stat has the number of links, and 7 the size
	$last_stat->[3] = $any_number;
	# only a plain file has a size that how far has been read can be held to
	if ( !defined($chunks) && -f $handle ) {
		my $read_to = sysseek( $handle, 0, SEEK_CUR );
		if ( defined($read_to) && $read_to > $last_stat->[7] ) {
			$last_stat->[7] = $read_to + 0;
		}
	}
	$! = $read_error;

	return $chunks;
} ## end sub get

# what is put in place of the number of links, != with it always being false. it
# is a object with nothing in it, there being no more to it than that
package    # split so that PAUSE does not index it
	POE::Wheel::ExtendedFollowTail::AnyNumber;

use overload '!=' => sub { return 0; };

1;    # End of POE::Wheel::ExtendedFollowTail
