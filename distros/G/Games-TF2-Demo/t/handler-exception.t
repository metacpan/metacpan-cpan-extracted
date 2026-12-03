use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use List::Util qw(first);
use Object::Pad 0.800;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

# Records every call; throws its exception (if any) at the first game event.
class Recorder :does(Games::TF2::Demo::Handler) {
	field $exception :param = undef;
	field @calls;
	method calls () { return [@calls] }

	method on_tick   ($tick)   { push @calls, 'tick' }
	method on_sound  ($sound)  { push @calls, 'sound' }
	method on_entity ($change) { push @calls, 'entity' }

	method on_game_event ($event) {
		my $first = !grep { $_ eq 'game_event' } @calls;
		push @calls, 'game_event';
		die $exception if $first && defined $exception;
	}
}

# Steps until a step throws; returns the exception and the steps taken.
sub step_until_thrown ( $demo, $handler ) {
	my $steps = 0;
	while (1) {
		++$steps;
		my $error = dies { $demo->step($handler) };
		return ( $error, $steps ) if defined $error;
	}
}

foreach my $case ( [ 'an object' => bless( {}, 'My::Exception' ) ], [ 'a string' => "Recorder gave up\n" ] ) {
	my ( $name, $exception ) = @$case;
	subtest "$name thrown by a handler" => sub {
		my ($error) = step_until_thrown( Games::TF2::Demo->new( file => $path ), Recorder->new( exception => $exception ) );
		if ( ref $exception ) {
			ref_is( $error, $exception, 'step throws the original object' );
		}
		else {
			is( $error, $exception, 'step throws the original string' );
		}
	};
}

subtest 'the rest of the frame is handled without the handler, the demo goes on' => sub {
	my ( $throwing_demo, $quiet_demo ) = map { Games::TF2::Demo->new( file => $path ) } 1 .. 2;
	my $throwing = Recorder->new( exception => "stop\n" );
	my $quiet    = Recorder->new;

	my ( undef, $steps ) = step_until_thrown( $throwing_demo, $throwing );
	$quiet_demo->step($quiet) foreach 1 .. $steps;
	my $first_event = 1 + first { $quiet->calls->[$_] eq 'game_event' } 0 .. $#{ $quiet->calls };
	ok( @{ $quiet->calls } > $first_event, 'the frame has more calls after its first game event' );
	is( scalar @{ $throwing->calls }, $first_event, 'but the throwing handler got none of them' );

	my $throwing_before = @{ $throwing->calls };
	my $quiet_before    = @{ $quiet->calls };
	ok( $throwing_demo->step($throwing), 'the next step goes on' );
	$quiet_demo->step($quiet);
	is( [ @{ $throwing->calls }[ $throwing_before .. $#{ $throwing->calls } ] ], [ @{ $quiet->calls }[ $quiet_before .. $#{ $quiet->calls } ] ], 'with the same calls as without the throw' );
};

done_testing;
