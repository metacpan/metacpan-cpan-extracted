#!perl
# the wheel as a wheel... what new refuses, and that letting go of it leaves
# nothing behind to keep the session going
use 5.010;
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TailRun;
use POE;

my $class = 'POE::Wheel::ExtendedFollowTail';
isa_ok( $class, 'POE::Wheel' );

append( "$dir/a.log", "one\n" );
my %good    = ( 'Filename' => "$dir/a.log", 'InputEvent' => 'line' );
my @refused = (
	[ { 'InputEvent' => 'line' }, qr/^\Q$class\E requires a Filename at / ],
	[ { 'Filename' => 'x' }, qr/^\Q$class\E requires a InputEvent at / ],
	[ { %good, 'FileName' => 'x' }, qr/^\Q$class\E does not take a FileName at / ],
	[ { %good, 'Seek' => 0 }, qr/^\Q$class\E does not take a Seek at / ],
	[ { %good, 'RescanStart' => 'middle' }, qr/^The RescanStart of a \Q$class\E has to be top or end at / ],
	[ { %good, 'RescanStart' => undef }, qr/^The RescanStart of a / ],
	[ { %good, 'RescanStart' => "top\n" }, qr/^The RescanStart of a / ],
	[ { %good, 'RescanInterval' => 0 }, qr/^The RescanInterval of a \Q$class\E has to be a number of seconds above zero at / ],
	[ { %good, 'PollInterval' => '-1' }, qr/^The PollInterval of a / ],
	[ { %good, 'Filename' => [] }, qr/^The Filename of a \Q$class\E has to be a file name or a non-empty array of them at / ],
	[ { %good, 'Filename' => [ 'x', '' ] }, qr/^The Filename of a / ],
	[ { %good, 'Positions' => [] }, qr/^The Positions of a \Q$class\E has to be a hash ref at / ],
	[ { %good, 'InputEvent' => sub { } }, qr/^The InputEvent of a \Q$class\E has to be the name of a event at / ],
);

my @lines;
my $destroyed = 0;
{
	no warnings 'redefine';
	my $destroy = \&POE::Wheel::ExtendedFollowTail::DESTROY;
	*POE::Wheel::ExtendedFollowTail::DESTROY = sub { $destroyed++; return $destroy->(@_); };
}
my $before;
POE::Session->create(
	'inline_states' => {
		'_start' => sub {
			foreach my $case (@refused) {
				my ( $args, $says ) = @{$case};
				ok( !eval { $class->new( %{$args} ); 1 }, 'refused' );
				like( $@, $says, 'and says why' );
			}
			ok( !eval { $class->new('Filename'); 1 }, 'a odd number of arguments is refused' );
			ok( !eval { $class->new( %good, 'Filename' => $dir ); 1 }, 'as is a directory given as a file' );
			is( $destroyed, 1, 'with nothing left of it' );

			my $one = $class->new(%good);
			my $two = $class->new( %good, 'Filename' => "$dir/*.log" );
			isnt( $one->ID, $two->ID, 'two have a ID each' );
			undef($one);
			undef($two);
			is( $destroyed, 3, 'one let go of is gone, nothing else holding it' );

			# let go of by the very event it sends
			$_[HEAP]{tail} = $class->new( %good, 'Filename' => "$dir/*.log", 'PollInterval' => 0.05, 'RescanInterval' => 0.05,
				'Positions' => { "$dir/a.log" => { 'inode' => 1, 'offset' => 0 } } );
		},
		'line' => sub {
			push( @lines, $_[ARG0] );
			delete( $_[HEAP]{tail} );
			$_[HEAP]{tail} = undef;
		},
	}
);
my $started = time;
POE::Kernel->run;
is_deeply( \@lines, ['one'], 'a wheel can be let go of from its own event' );
is( $destroyed, 4, 'and is gone' );
cmp_ok( time - $started, '<', 10, 'and the session ends with nothing of it left to wait on' );

# what a read leaves in $! is how FollowTail tells a error from the end of a
# file, so it has to come through the driver as it was. a handle open only for
# writing can not be read, and a pipe has no position to ask for
{
	my $driver = POE::Wheel::ExtendedFollowTail::Driver->new;
	$driver->{last_stat} = [ (0) x 8 ];
	open( my $write_only, '>>', "$dir/a.log" ) || die($!);
	my ( $chunks, $error );
	{
		no warnings 'io';
		$chunks = $driver->get($write_only);
		$error  = $! + 0;
	}
	ok( !defined($chunks), 'a read that fails returns nothing' );
	cmp_ok( $error, '!=', 0, 'and says so' );

	$driver = POE::Wheel::ExtendedFollowTail::Driver->new;
	$driver->{last_stat} = [ (0) x 8 ];
	pipe( my $reader, my $writer ) || die($!);
	syswrite( $writer, "one\n" );
	close($writer);
	is_deeply( $driver->get($reader), ["one\n"], 'a pipe is read' );
	$chunks = $driver->get($reader);
	$error  = $! + 0;
	ok( !defined($chunks), 'to its end' );
	is( $error, 0, 'which is no error' );
	is( $driver->{last_stat}[7], 0, 'and it is not given a size' );
}

done_testing;
