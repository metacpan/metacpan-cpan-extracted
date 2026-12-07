package Rmath;
use v5.36;
use Math::Rmath ();
our @ISA = ('Math::Rmath');
sub import {
    shift;
    unshift @_, 'Math::Rmath';
    goto &Math::Rmath::import;
}
1;

__END__

=head1 NAME

Rmath - Compatibility function imports for Math::Rmath

=head1 AUTHOR

Dr Suman Khanal

=head1 LICENSE

GPL-2-or-later.

=cut
