use strict;
use warnings;
use Data::Struct::Shared;

my $s = Data::Struct::Shared->new_memfd('mesh', [
    frame => 'u64', points => 'f32[4,3]',
]);
my $points = $s->as_pdl_alias('points');
for my $vertex (0 .. 3) {
    $points->set(0, $vertex, $vertex / 3);
    $points->set(1, $vertex, 1);
    $points->set(2, $vertex, 0);
}
$s->set(frame => 1);

my $renderer = Data::Struct::Shared->new_from_fd($s->memfd);
my $live = $renderer->as_pdl_alias('points');
printf "frame %d, vertex 3 = (%g, %g, %g)\n",
    $renderer->get('frame'), map { $live->at($_, 3) } 0 .. 2;
