package SceneText;
use 5.010;
use strict;
use warnings;

# A scene as text, a line a number, so that two can be compared and one
# can be kept in a file.

my @seeds = ([ 'tulip', 3 ], [ 'amber', 5 ], [ '7', 2 ], [ '', 16 ], [ 'north kite', 8 ], [ "\0\xff seed", 4 ]);
sub seeds { @seeds }

sub of {
    my ($scene) = @_;
    my @lines = ("look $scene->{look}", "colours $scene->{colours}");
    push @lines, "mirrors $_ $scene->{mirrors}{$_}" for sort keys %{ $scene->{mirrors} };
    for my $name (sort keys %{ $scene->{ground} }) {
        my $value = $scene->{ground}{$name};
        # A list is its numbers, and a list of lists its lists in turn.
        $value = join ' ', map { ref $_ ? "(@$_)" : $_ } @$value if ref $value;
        push @lines, "ground $name $value";
    }
    for my $part (qw(slide)) {
        push @lines, "$part $_ $scene->{$part}{$_}" for sort keys %{ $scene->{$part} };
    }
    my $n = 0;
    for my $shape (@{ $scene->{shapes} }) {
        push @lines, "shape $n $_ $shape->{$_}" for sort keys %$shape;
        $n++;
    }
    return join '', map { "$_\n" } @lines;
}

# A scene in space as text, the same way.
sub of3 {
    my ($scene) = @_;
    my @lines = ("look $scene->{look}", "colours $scene->{colours}", "room $scene->{room}", "size @{ $scene->{size} }",
        "light_lean $scene->{light_lean}", "light_turn $scene->{light_turn}");
    for my $name (sort keys %{ $scene->{eye} }) {
        my $value = $scene->{eye}{$name};
        push @lines, "eye $name " . (ref $value ? "@$value" : $value);
    }
    my $n = 0;
    for my $solid (@{ $scene->{solids} }) {
        push @lines, map { "solid $n $_ " . (ref $solid->{$_} ? "@{ $solid->{$_} }" : $solid->{$_}) } sort keys %$solid;
        $n++;
    }
    return join '', map { "$_\n" } @lines;
}

sub file3 {
    my ($dir, $n) = @_;
    return File::Spec->catfile($dir, "scene-$n.txt");
}

sub file {
    my ($dir, $n) = @_;
    return File::Spec->catfile($dir, "scene-$n.txt");
}

1;
