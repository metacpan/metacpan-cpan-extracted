package WithoutAlien;
use strict;
use warnings;

# Make absence deterministic even on a machine with Alien::RiceMath installed.
unshift @INC, sub {
    die "Alien::RiceMath is unavailable for this test\n" if $_[1] eq 'Alien/RiceMath.pm';
    return;
};

1;
__END__
=head1 NAME

WithoutAlien - prevent Alien::RiceMath discovery in standalone dist tests

=cut
