#!perl
# following... where a file is read from, globs, rotation, and what is sent
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TailRun;
use POE;

# what has been sent holds the passed
sub has {
	my ($what) = @_;
	return sub { return scalar( grep { $_ eq $what } @{ $_[0]{got} } ); };
}

#
# where one is read from when the wheel is made
#

append( "$dir/old.log", "one\ntwo\n" );
append( "$dir/seen.log", "one\ntwo\nthree\n" );
append( "$dir/other.log", "one\ntwo\n" );
append( "$dir/short.log", "one\n" );
my $run = tail_run(
	{
		'Filename'  => [ map { "$dir/$_.log" } qw( old seen other short late ) ],
		'Positions' => {
			"$dir/seen.log"  => { 'inode' => inode_of("$dir/seen.log"),  'offset' => 4 },
			"$dir/other.log" => { 'inode' => 1,                          'offset' => 4 },
			"$dir/short.log" => { 'inode' => inode_of("$dir/short.log"), 'offset' => 400 },
		},
	},
	[
		sub {
			my @got = @{ $_[0]{got} };
			is_deeply(
				[ grep { /^follow/ } @got ],
				[ map { 'follow ' . $_ } 'late.log undef', 'old.log undef', 'other.log 0', 'seen.log 4', 'short.log 0' ],
				'each is said to be followed, and from where'
			);
			is_deeply( [ grep { /^line old/ } @got ], [], 'one with no position is read from the end' );
			is_deeply( [ grep { /^line seen/ } @got ], [ 'line seen.log two', 'line seen.log three' ], 'one with a position from there' );
			is_deeply( [ grep { /^line other/ } @got ], [ 'line other.log one', 'line other.log two' ], 'one of another file from the top' );
			is_deeply( [ grep { /^line short/ } @got ], ['line short.log one'], 'as is one shorter than its position' );
			foreach my $name ( 'seen', 'other', 'short' ) {
				my ($first) = grep { / $name\.log/ } @got;
				like( $first, qr/^follow/, 'and for ' . $name . '.log that is ahead of any line of it' );
			}
			is_deeply( [ $_[0]{tail}->files ], [ map { "$dir/$_.log" } qw( late old other seen short ) ], 'files has them all, there or not' );
			append( "$dir/late.log", "first\nsecond\n" );
			append( "$dir/old.log",  "three\n" );
		},
		has('line seen.log three')
	],
	[
		sub {
			is_deeply(
				[ grep { /late/ } @{ $_[0]{got} } ],
				[ 'reset late.log', 'line late.log first', 'line late.log second' ],
				'one that was not there is read from the top once it is'
			);
			is_deeply( [ grep { /old/ } @{ $_[0]{got} } ], ['line old.log three'], 'and what is added to one comes' );
			is_deeply( [ keys( %{ $_[0]{ids} } ) ], [ $_[0]{tail}->ID ], 'every event having the ID of the wheel' );
		},
		has('line late.log second')
	],
);

#
# globs, and where one found by a recheck is read from
#

mkdir("$dir/glob") || die($!);
mkdir("$dir/glob/dir.log") || die($!);
append( "$dir/glob/a.log", "old\n" );
foreach my $start ( undef, 'top', 'end' ) {
	unlink("$dir/glob/b.log");
	tail_run(
		{ 'Filename' => [ "$dir/glob/*.log", "$dir/glob/a.log" ], defined($start) ? ( 'RescanStart' => $start ) : () },
		[
			sub {
				is_deeply( $_[0]{got}, ['follow glob/a.log undef'], 'a glob is what it matches, the once, and no directory' );
				append( "$dir/glob/b.log", "early\n" );
			},
			has('follow glob/a.log undef')
		],
		[
			sub {
				my $wanted = ( $start // 'top' ) eq 'top' ? [ 'follow glob/b.log 0', 'line glob/b.log early' ] : ['follow glob/b.log undef'];
				is_deeply( $_[0]{got}, $wanted, 'a file found by a recheck with a RescanStart of ' . ( $start // 'none' ) );
				append( "$dir/glob/b.log", "later\n" );
			},
			sub { return $_[0]{tail}->files == 2; }
		],
		[
			sub {
				is_deeply( $_[0]{got}, ['line glob/b.log later'], 'and what is added to it comes' );
				unlink("$dir/glob/b.log");
			},
			has('line glob/b.log later')
		],
		[
			sub {
				is_deeply( $_[0]{got}, ['unfollow glob/b.log'], 'one that is gone is let go of' );
				is_deeply( [ $_[0]{tail}->files ], ["$dir/glob/a.log"], 'and no longer among the files' );
				ok( !exists( $_[0]{tail}->positions->{"$dir/glob/b.log"} ), 'nor the positions' );
			},
			has('unfollow glob/b.log')
		],
	);
} ## end foreach my $start ( undef, 'top', 'end' )

# a position is what counts, however the file was found
append( "$dir/glob/held", "one\ntwo\n" );
tail_run(
	{
		'Filename'    => "$dir/glob/*.log",
		'RescanStart' => 'top',
		'Positions'   => { "$dir/glob/c.log" => { 'inode' => inode_of("$dir/glob/held"), 'offset' => 4 } },
	},
	sub { rename( "$dir/glob/held", "$dir/glob/c.log" ) || die($!); },
	[ sub { is_deeply( [ grep { /c\.log/ } @{ $_[0]{got} } ], [ 'follow glob/c.log 4', 'line glob/c.log two' ], 'one found by a recheck with a position is read from there' ); }, has('line glob/c.log two') ],
);

#
# rotation
#

foreach my $how ( 'moved', 'truncated' ) {
	my $log = "$dir/$how.log";
	append( $log, "one\nhalf of the o" );
	tail_run(
		{ 'Filename' => $log, 'Positions' => { $log => { 'inode' => 1, 'offset' => 0 } } },
		[
			sub {
				is_deeply( $_[0]{got}, [ "follow $how.log 0", "line $how.log one" ], 'a half written line waits for its end' );
				append( $log, "ld\ntwo\nunfin" );
			},
			has("line $how.log one")
		],
		[
			sub {
				is_deeply( $_[0]{got}, [ "line $how.log half of the old", "line $how.log two" ], 'and comes whole with it' );
				if ( $how eq 'moved' ) {
					rename( $log, $log . '.1' ) || die($!);
				} else {
					truncate( $log, 0 ) || die($!);
				}
				append( $log, "new\n" );
			},
			has("line $how.log two")
		],
		[
			sub {
				is_deeply(
					$_[0]{got},
					[ "line $how.log unfin", "reset $how.log", "line $how.log new" ],
					'one half written when the file is ' . $how . ' comes on its own, ahead of the new file'
				);
			},
			has("line $how.log new")
		],
	);
} ## end foreach my $how ( 'moved', 'truncated' )

# a file that a glob matches going for good with a line half written
append( "$dir/glob/gone.log", "one\nunfin" );
tail_run(
	{ 'Filename' => "$dir/glob/g*.log", 'Positions' => { "$dir/glob/gone.log" => { 'inode' => 1, 'offset' => 0 } } },
	[ sub { unlink("$dir/glob/gone.log"); }, has('line glob/gone.log one') ],
	[ sub { is_deeply( $_[0]{got}, [ 'line glob/gone.log unfin', 'unfollow glob/gone.log' ], 'comes before it is let go of' ); }, has('unfollow glob/gone.log') ],
);

#
# hard links... one made or removed changes how many the file has and nothing
# else, so it is no rotation. one that comes with a rotation still is
#

my $linked = "$dir/linked.log";
append( $linked, "one\nhalf" );
my $linked_inode = inode_of($linked);
tail_run(
	{ 'Filename' => $linked, 'IdleEvent' => 'idle', 'Positions' => { $linked => { 'inode' => $linked_inode, 'offset' => 0 } } },
	[
		sub {
			is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], [ 'follow linked.log 0', 'line linked.log one' ], 'the file is read' );
			link( $linked, $linked . '.backup' ) || die($!);
		},
		has('idle linked.log')
	],
	[
		sub {
			is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], [], 'a hard link made to it sends nothing' );
			is_deeply( $_[0]{tail}->positions->{$linked}, { 'inode' => $linked_inode, 'offset' => 4 }, 'nor does it change the position' );
			append( $linked, " and half\ntwo\n" );
		},
		has('idle linked.log')
	],
	[
		sub {
			is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], [ 'line linked.log half and half', 'line linked.log two' ], 'and what is added after comes, the half written line whole' );
			unlink( $linked . '.backup' ) || die($!);
		},
		has('line linked.log two')
	],
	[
		sub {
			is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], [], 'nor does removing it send anything' );
			# one made and lines added ahead of the same look at the file
			link( $linked, $linked . '.backup' ) || die($!);
			append( $linked, "three\n" );
		},
		has('idle linked.log')
	],
	[
		sub {
			is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], ['line linked.log three'], 'one made as lines are added has only those come' );
			truncate( $linked, 0 ) || die($!);
			unlink( $linked . '.backup' ) || die($!);
			append( $linked, "four\n" );
		},
		has('line linked.log three')
	],
	[
		sub {
			is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], [ 'reset linked.log', 'line linked.log four' ], 'one removed as it is truncated is still a reset' );
			# rotated by linking the old name and moving a new file over it, the
			# new one the longer of the two
			link( $linked, $linked . '.1' ) || die($!);
			append( $linked . '.new', "five is longer than what was there\n" );
			rename( $linked . '.new', $linked ) || die($!);
		},
		has('line linked.log four')
	],
	[
		sub {
			is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], [ 'reset linked.log', 'line linked.log five is longer than what was there' ], 'as is a file rotated by way of a link' );
			is_deeply( $_[0]{tail}->positions->{$linked}, { 'inode' => inode_of($linked), 'offset' => -s $linked }, 'the position being of the new one' );
		},
		has('line linked.log five is longer than what was there')
	],
);

# one that was not there at the start, and one read from the end
append( "$dir/linkend.log", "old\n" );
tail_run(
	{ 'Filename' => [ "$dir/linkend.log", "$dir/linklate.log" ], 'IdleEvent' => 'idle' },
	[ sub { append( "$dir/linklate.log", "late\n" ); }, has('idle linkend.log') ],
	[
		sub {
			foreach my $name ( 'linkend', 'linklate' ) {
				link( "$dir/$name.log", "$dir/$name.backup" ) || die($!);
			}
		},
		has('line linklate.log late')
	],
	[ sub { is_deeply( [ grep { !/^idle/ } @{ $_[0]{got} } ], [], 'nor does one to a file read from the end or that came later' ); }, has('idle linklate.log') ],
);

#
# truncated just after what is new has been read, which is ahead of the size of
# the file being looked at again. done from the event for the line, so that it
# always is then
#

foreach my $start ( '', "one\n" ) {
	my $log  = "$dir/cut" . length($start) . '.log';
	my $says = length($start) ? 'one with something in it' : 'one that was empty';
	append( $log, $start );
	my ( $tail, @got );
	POE::Session->create(
		'inline_states' => {
			'_start' => sub {
				$tail = POE::Wheel::ExtendedFollowTail->new(
					'Filename'     => $log,
					'InputEvent'   => 'line',
					'ResetEvent'   => 'reset',
					'PollInterval' => 0.05,
				);
				$_[KERNEL]->delay( 'add' => 0.3 );
				$_[KERNEL]->delay( 'more' => 0.8 );
				$_[KERNEL]->delay( 'stop' => 1.5 );
			},
			'add'  => sub { append( $log, "a line longer than what comes after\nunfin" ); },
			'line' => sub {
				push( @got, $_[ARG0] );
				if ( $_[ARG0] =~ /^a line/ ) {
					truncate( $log, 0 ) || die($!);
				}
			},
			'reset' => sub { push( @got, 'reset' ); },
			'more'  => sub { append( $log, "new\n" ); },
			'stop'  => sub {
				is_deeply( $tail->positions->{$log}, { 'inode' => inode_of($log), 'offset' => 4 }, $says . ', truncated as soon as it is read, has the position of what it now is' );
				undef($tail);
			},
		}
	);
	POE::Kernel->run;
	is_deeply( \@got, [ 'a line longer than what comes after', 'unfin', 'reset', 'new' ], 'and it is a reset, nothing after being missed' );
} ## end foreach my $start ( '', "one\n" )

#
# what is sent
#

append( "$dir/idle.log", "one\n" );
tail_run(
	{ 'Filename' => "$dir/idle.log", 'IdleEvent' => 'idle' },
	[
		sub {
			ok( ( grep { $_ eq 'idle idle.log' } @{ $_[0]{got} } ), 'a IdleEvent is sent when asked for' );
			$_[0]{tail}->event( 'IdleEvent' => undef, 'InputEvent' => 'follow' );
			ok( !eval { $_[0]{tail}->event( 'InputEvent' => undef ); 1 }, 'a InputEvent can not be done with out' );
			ok( !eval { $_[0]{tail}->event( 'Filename' => 'x' ); 1 }, 'nor what is no event be changed' );
		},
		has('idle idle.log')
	],
	sub { append( "$dir/idle.log", "two\n" ); },
	[
		sub {
			is( scalar( grep { /^idle/ } @{ $_[0]{got} } ), 0, 'and not once it no longer is' );
			is( scalar( @{ $_[0]{got} } ), 1, 'the line being sent by the new event' );
		},
		sub { return @{ $_[0]{got} }; }
	],
);

done_testing;
