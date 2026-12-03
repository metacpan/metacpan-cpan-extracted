package WWW::iDRAC::Error;

# ABSTRACT: Exception base class for WWW::iDRAC

use Moo;

# No namespace::autoclean here: it would remove the overload stub.
use overload '""' => sub { $_[0]->message }, fallback => 1;

our $VERSION = '0.001';


has message => (
  is       => 'ro',
  required => 1
);


sub throw {
  my ( $class, %arg ) = @_;
  die $class->new(%arg);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Error - Exception base class for WWW::iDRAC

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use Scalar::Util qw( blessed );

    my $ok = eval { $idrac->power->cycle; 1 };
    if ( !$ok && blessed $@ && $@->isa('WWW::iDRAC::Error::Unsupported') ) { ... }

=head1 DESCRIPTION

Every error WWW::iDRAC raises is an object of one of four subclasses:
L<WWW::iDRAC::Error::Validation> for wrong arguments,
L<WWW::iDRAC::Error::Network> when no answer arrived (HTTP or SSH),
L<WWW::iDRAC::Error::API> when the iDRAC answered with an error (an HTTP
status, or an C<ERROR:> that racadm printed), and
L<WWW::iDRAC::Error::Unsupported> when this controller does not have what was
asked for. All of them stringify to their message, so plain C<$@> matching
keeps working.

=head2 message

The human-readable description. The object stringifies to it.

=head2 throw

    WWW::iDRAC::Error::Validation->throw( message => 'host is required' );

Builds the exception and dies with it.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
