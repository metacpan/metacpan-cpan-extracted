package Games::TF2::Demo::Error;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Readonly;

use Exception::Class (
	'Games::TF2::Demo::Error',
	'Games::TF2::Demo::Error::IO'          => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Truncated'   => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Malformed'   => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Unsupported' => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::State'       => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Argument'    => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Internal'    => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Network'     => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Timeout'     => { isa => 'Games::TF2::Demo::Error' },
	'Games::TF2::Demo::Error::Rejected'    => { isa => 'Games::TF2::Demo::Error' },
);

# The kind of each tfdemo_status error of tfdemo.h; its class is the kind
# with a capital (IO in capitals).
Readonly my %KIND_OF_STATUS => (
	1  => 'io',
	2  => 'truncated',
	3  => 'malformed',
	4  => 'unsupported',
	5  => 'state',
	6  => 'argument',
	7  => 'internal',
	8  => 'network',
	9  => 'timeout',
	10 => 'rejected',
);
Readonly my %CLASS_OF_KIND => map { $_ => __PACKAGE__ . '::' . ( $_ eq 'io' ? 'IO' : ucfirst ) } values %KIND_OF_STATUS;
Readonly my %KIND_OF_CLASS => reverse %CLASS_OF_KIND;

sub kind ($self) {
	return $KIND_OF_CLASS{ ref $self } // 'error';
}

# Throws the error of a tfdemo_status with the library's message. A status
# tfdemo.h does not define is an internal error.
sub throw_status ( $class, $status, $message ) {
	my $kind = $KIND_OF_STATUS{$status};
	die Games::TF2::Demo::Error::Internal->new( message => "unknown tfdemo_status $status: $message" ) unless defined $kind;
	die $CLASS_OF_KIND{$kind}->new( message => $message );
}

1;

__END__

=head1 NAME

Games::TF2::Demo::Error - The errors of Games::TF2::Demo

=head1 SYNOPSIS

	use Feature::Compat::Try;
	no if $] >= 5.034, warnings => qw(experimental::try);

	try {
		Games::TF2::Demo->new( file => 'cut-short.dem' )->run($handler);
	}
	catch ($error) {
		die $error unless ref $error && $error->isa('Games::TF2::Demo::Error');
		warn sprintf "%s: %s\n", $error->kind, $error->message;
	}

=head1 DESCRIPTION

Every failure of L<Games::TF2::Demo> and L<Games::TF2::Server> is thrown as an L<Exception::Class>
object of a subclass of C<Games::TF2::Demo::Error>, one for each error
status of libtfdemo's C API. The message is the library's
(C<tfdemo_last_error>), which says what went wrong and where; mistakes
the binding finds itself, such as a missing constructor argument, are
C<Games::TF2::Demo::Error::Argument> with a message that starts with
C<Games::TF2::Demo:>.

An exception a handler throws is not wrapped: L<Games::TF2::Demo/step>,
L<Games::TF2::Demo/run> and L<Games::TF2::Server/run> throw it again as
it was.

=head1 CLASSES

	Class                                   kind         Status
	--------------------------------------  -----------  ------------------------
	Games::TF2::Demo::Error::IO             io           TFDEMO_ERROR_IO
	Games::TF2::Demo::Error::Truncated      truncated    TFDEMO_ERROR_TRUNCATED
	Games::TF2::Demo::Error::Malformed      malformed    TFDEMO_ERROR_MALFORMED
	Games::TF2::Demo::Error::Unsupported    unsupported  TFDEMO_ERROR_UNSUPPORTED
	Games::TF2::Demo::Error::State          state        TFDEMO_ERROR_STATE
	Games::TF2::Demo::Error::Argument       argument     TFDEMO_ERROR_ARGUMENT
	Games::TF2::Demo::Error::Internal       internal     TFDEMO_ERROR_INTERNAL
	Games::TF2::Demo::Error::Network        network      TFDEMO_ERROR_NETWORK
	Games::TF2::Demo::Error::Timeout        timeout      TFDEMO_ERROR_TIMEOUT
	Games::TF2::Demo::Error::Rejected       rejected     TFDEMO_ERROR_REJECTED

=over

=item C<IO>: the file could not be read.

=item C<Truncated>: the data ends early, such as a demo cut off in the
middle of a frame.

=item C<Malformed>: the data contradicts the format.

=item C<Unsupported>: valid, but not readable by libtfdemo.

=item C<State>: refers to something not known (yet). Once a step has
failed, every later step fails with this error. Calling C<step> or
C<run> from a handler is one too.

=item C<Argument>: a wrong argument.

=item C<Internal>: anything else, such as running out of memory.

=item C<Network>: of a connection: the address does not resolve, or the
socket fails.

=item C<Timeout>: of a connection: the server did not answer in time.

=item C<Rejected>: of a connection: the server refused it, with its
reason, or the LAN guard of a player did (see L<Games::TF2::Server::Player>).

=back

=head1 METHODS

The methods of L<Exception::Class::Base>, such as C<message>, and:

=head2 kind

The kind of the error, the lower case name of its class: C<io>,
C<truncated>, C<malformed>, C<unsupported>, C<state>, C<argument>,
C<internal>, C<network>, C<timeout> or C<rejected>.

=head2 throw_status

	Games::TF2::Demo::Error->throw_status( $status, $message );

Throws the error of a C<tfdemo_status> number with the message. Used by
the XS code; a status the C API does not define is thrown as C<Internal>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
