use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use Object::Pad 0.800;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

# Compares the first updates of players with the whole entity, read in
# the callback.
class Updates :does(Games::TF2::Demo::Handler) {
	field $demo :param;
	field @pairs;
	method pairs () { return [@pairs] }

	method on_entity ($change) {
		return unless $change->change eq 'updated' && $change->class_name eq 'CTFPlayer' && @pairs < 50;
		push @pairs, [ $change, $demo->entity( $change->index ) ];
	}
}

my $demo    = Games::TF2::Demo->new( file => $path );
my $handler = Updates->new( demo => $demo );
my $frames  = 0;
1 while $demo->step($handler) && ++$frames < 3000;

my $pairs = $handler->pairs;
is( scalar @$pairs, 50, 'player updates seen' );
foreach my $pair (@$pairs) {
	my ( $change, $entity ) = @$pair;
	my @changed = sort keys $change->props->%*;
	ok( @changed > 0 && @changed < keys $entity->props->%*, 'an update carries some of the props, not all' ) or last;
	is( { map { $_ => $entity->prop($_) } @changed }, $change->props, 'the props it carries are the entity\'s values now' ) or last;
}
like( [ map { keys $_->[0]->props->%* } @$pairs ], bag { item qr/\ADT_\w+\.\w/; etc }, 'keys are table.prop' );

done_testing;
