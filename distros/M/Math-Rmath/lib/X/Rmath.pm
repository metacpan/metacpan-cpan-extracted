package X::Rmath;
use v5.36;
use overload '""' => sub { $_[0]{message} }, fallback => 1;
package X::Rmath::InvalidArgument;
our @ISA = ('X::Rmath');
package X::Rmath::Domain;
our @ISA = ('X::Rmath');
package X::Rmath::Unsupported;
our @ISA = ('X::Rmath');
1;

__END__

=head1 NAME

X::Rmath - Exceptions for Math::Rmath

=head1 AUTHOR

Dr Suman Khanal

=head1 LICENSE

GPL-2-or-later.

=cut
