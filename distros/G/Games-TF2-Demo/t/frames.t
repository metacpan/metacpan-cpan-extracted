use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

my $demo = Games::TF2::Demo->new( file => $path, entities => 0 );
is( [ $demo->last_frame_type, $demo->last_frame_tick ], [ undef, 0 ], 'nothing before the first step' );

my %frames;
my $quiet = TestDemos::Quiet->new;
while (1) {
	my $more = $demo->step($quiet);
	++$frames{ $demo->last_frame_type } if $more;
	last unless $more;
}
++$frames{ $demo->last_frame_type };

# The packets of the tfdemo tool's info command.
is( \%frames,               { DataTables => 1, Packet => 121375, Signon => 3, Stop => 1, StringTables => 1, SyncTick => 1 }, 'each frame by type' );
is( $demo->last_frame_tick, 121403,                                                                                          'the last frame tick' );

done_testing;
