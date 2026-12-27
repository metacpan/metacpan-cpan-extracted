#!perl
# positions... carrying on from them loses nothing and hands nothing over twice
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TailRun;

sub has {
	my ($what) = @_;
	return sub { return scalar( grep { $_ eq $what } @{ $_[0]{got} } ); };
}

my $log = "$dir/a.log";
append( $log, '' );
my $saved;
tail_run(
	{ 'Filename' => $log },
	sub {
		is_deeply( $_[0]{tail}->positions, { $log => { 'inode' => inode_of($log), 'offset' => 0 } }, 'a empty file has been read to 0' );
		like( $_[0]{tail}->positions->{$log}{offset}, qr/^0\z/, 'which is a plain number' );
		append( $log, "one\npart" );
	},
	[
		sub {
			$saved = $_[0]{tail}->positions;
			is( $saved->{$log}{offset}, 4, 'one with a line half written has been to the start of that line' );
			$saved->{$log}{offset} = 4000;
			is( $_[0]{tail}->positions->{$log}{offset}, 4, 'what is returned is not the wheel\'s own' );
			$saved = $_[0]{tail}->positions;
		},
		has('line a.log one')
	],
);

append( $log, "ial\nwhile down\n" );
tail_run(
	{ 'Filename' => $log, 'Positions' => $saved },
	[
		sub {
			is_deeply( $_[0]{got}, [ 'follow a.log 4', 'line a.log partial', 'line a.log while down' ], 'carrying on hands over the whole of it, and what came since' );
			$saved = $_[0]{tail}->positions;
			is( $saved->{$log}{offset}, -s $log, 'and is then at the end' );
		},
		has('line a.log while down')
	],
);
tail_run( { 'Filename' => $log, 'Positions' => $saved }, [ sub { is_deeply( $_[0]{got}, [ 'follow a.log ' . -s $log ], 'carrying on with nothing new hands over nothing' ); }, has( 'follow a.log ' . -s $log ) ] );

# part way through a rotation, the old file still being the one open
my $old_inode = inode_of($log);
tail_run(
	{ 'Filename' => $log, 'Positions' => $saved, 'PollInterval' => 0.5 },
	[
		sub {
			rename( $log, $log . '.1' ) || die($!);
			append( $log, 'x' x 400 . "\n" );
			is( $_[0]{tail}->positions->{$log}{inode}, $old_inode, 'just after a rotation the position is of the file that was read' );
		},
		has( 'follow a.log ' . -s $log )
	],
	[ sub { is_deeply( $_[0]{tail}->positions->{$log}, { 'inode' => inode_of($log), 'offset' => 401 }, 'and once the new one is read, of that' ); $saved = $_[0]{tail}->positions; }, has( 'line a.log ' . 'x' x 400 ) ],
);

# rotated away and not back, with positions never asked for till then
append( "$dir/away.log", "one\n" );
my $away_inode = inode_of("$dir/away.log");
my $away;
tail_run(
	{ 'Filename' => "$dir/away.log", 'IdleEvent' => 'idle' },
	[ sub { unlink("$dir/away.log"); }, has('idle away.log') ],
	[ sub { $away = $_[0]{tail}->positions; is( $away->{"$dir/away.log"}{inode}, $away_inode, 'one that is gone but still followed has the position it had' ); }, sub { return !defined( $_[0]{tail}{following}{"$dir/away.log"}{tail}[0] ); } ],
);
append( "$dir/keep", '' );
append( "$dir/away.log", "new\n" );
tail_run( { 'Filename' => "$dir/away.log", 'Positions' => $away }, [ sub { is_deeply( $_[0]{got}, [ 'follow away.log 0', 'line away.log new' ], 'so a new one there after a restart is read from the top' ); }, has('line away.log new') ] );

# what it is handed that is not its own, or is not a position
tail_run(
	{
		'Filename'  => $log,
		'Positions' => {
			%{$saved},
			"$dir/keep"    => { 'inode' => 7, 'offset' => 9 },
			"$dir/nowhere" => { 'inode' => 7, 'offset' => 9 },
			"$dir/a.log.1" => { 'inode' => 'x', 'offset' => 9 },
			"$dir/away.log" => 'no position',
		}
	},
	sub {
		is_deeply(
			$_[0]{tail}->positions,
			{ %{$saved}, "$dir/keep" => { 'inode' => 7, 'offset' => 9 } },
			'one of a file on disk that is not followed is kept, and one of a file that is gone, or that is no position, is not'
		);
	}
);

# a good many lines and stops, every line coming the once and in order
my $busy = "$dir/busy.log";
append( $busy, '' );
my ( $at, $next, @all ) = ( { $busy => { 'inode' => inode_of($busy), 'offset' => 0 } }, 1 );
foreach my $round ( 1 .. 12 ) {
	my $text = join( '', map { 'line ' . $next++ . "\n" } 1 .. 50 );
	my $cut  = int( length($text) * $round / 13 );
	append( $busy, substr( $text, 0, $cut ) );
	tail_run(
		{ 'Filename' => $busy, 'Positions' => $at, 'IdleEvent' => 'idle' },
		[ sub { push( @all, grep { /^line busy/ } @{ $_[0]{got} } ); $at = $_[0]{tail}->positions; }, has('idle busy.log') ],
	);
	append( $busy, substr( $text, $cut ) );
	if ( $round % 4 == 0 ) {
		# rotated with it running, so that nothing of the old one is missed
		tail_run(
			{ 'Filename' => $busy, 'Positions' => $at, 'IdleEvent' => 'idle' },
			[ sub { push( @all, grep { /^line busy/ } @{ $_[0]{got} } ); rename( $busy, "$busy.$round" ) || die($!); append( $busy, 'line ' . $next++ . "\n" ); }, has('idle busy.log') ],
			[ sub { push( @all, grep { /^line busy/ } @{ $_[0]{got} } ); $at = $_[0]{tail}->positions; }, has('reset busy.log') ],
		);
	}
} ## end foreach my $round ( 1 .. 12 )
tail_run( { 'Filename' => $busy, 'Positions' => $at, 'IdleEvent' => 'idle' }, [ sub { push( @all, grep { /^line busy/ } @{ $_[0]{got} } ); }, has('idle busy.log') ] );
is( scalar(@all), $next - 1, 'as many lines as were written' );
is_deeply( \@all, [ map { 'line busy.log line ' . $_ } 1 .. $next - 1 ], 'each the once and in order' );

done_testing;
