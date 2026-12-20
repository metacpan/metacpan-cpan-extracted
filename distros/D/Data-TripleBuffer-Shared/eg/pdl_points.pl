use strict;
use warnings;
use PDL;
use Data::TripleBuffer::Shared;

my $tb = Data::TripleBuffer::Shared->new(undef, 'f32', [32768, 3], slots => 4, keep => 2);

for my $step (1 .. 2) {
    my $slot = $tb->writer_slot;
    next unless defined $slot;
    my $points = $tb->as_pdl_alias($slot);
    $points .= sequence(float, 3, 32768) * $step;
    undef $points;
    $tb->publish($slot, $step / 60);
}

my @frames = $tb->acquire_recent(2);
if (@frames == 2) {
    my ($new, $old) = map $tb->as_pdl_alias($_->[0]), @frames;
    my $interpolated = ($old + $new) / 2;
    say_first_point($interpolated);
}
$tb->release($_->[0]) for @frames;

sub say_first_point {
    my ($points) = @_;
    print "interpolated first point: ", $points->slice(':,(0)'), "\n";
}
