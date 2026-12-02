package Infisical::SDK::Error;

use Moo;
use Types::Standard qw(Str Int);

use overload
    q{""}    => sub { $_[0]->as_string },
    bool     => sub { 1 },
    fallback => 1;

my $INTERNAL_PACKAGE = join '|',
    map { quotemeta } qw(Infisical::SDK Moo Method::Generate Sub::Quote Type:: Eval::TypeTiny);

has message => (
    is       => 'ro',
    isa      => Str,
    required => 1,
);

has file => (
    is  => 'ro',
    isa => Str,
);

has line => (
    is  => 'ro',
    isa => Int,
);

sub throw {
    my ( $class, @args ) = @_;
    my %args = @args == 1 ? ( message => $args[0] ) : @args;

    my $level = 0;
    while ( my ( $package, $file, $line ) = caller $level++ ) {
        next if $package =~ /\A(?:$INTERNAL_PACKAGE)\b/x;
        @args{qw(file line)} = ( $file, $line );
        last;
    }

    # The caller's location is already in the object, which croak would only duplicate.
    die $class->new(%args);    ## no critic (ErrorHandling::RequireCarping)
}

sub as_string {
    my ($self) = @_;
    return $self->message . "\n" unless defined $self->file;
    return sprintf "%s at %s line %d.\n", $self->message, $self->file, $self->line;
}

# Loaded after the base class is fully defined, since each subclass extends it.
require Infisical::SDK::Error::ApprovalRequired;
require Infisical::SDK::Error::Network;
require Infisical::SDK::Error::Request;
require Infisical::SDK::Error::Validation;

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Error - Exceptions thrown by Infisical::SDK

=head1 SYNOPSIS

    use Scalar::Util qw(blessed);

    my $secret = eval { $infisical->secrets->get(%args) };
    if ( my $err = $@ ) {
        die $err unless blessed $err && $err->isa('Infisical::SDK::Error');

        if ( $err->isa('Infisical::SDK::Error::Request') ) {
            warn sprintf "Infisical returned %d: %s (request %s)\n",
                $err->status_code, $err->message, $err->request_id // 'n/a';
        }
    }

=head1 DESCRIPTION

Every exception L<Infisical::SDK> throws is an object of this class or one of
its subclasses. An exception stringifies to its message followed by the file
and line in your code that made the failing call, like a plain C<die>, so an
uncaught one still reads well.

The SDK never puts the secret values or credentials you send into an
exception. The message and C<body> of an L<Infisical::SDK::Error::Request>
are what the server returned, unchanged.

=head1 HIERARCHY

    Infisical::SDK::Error                        anything else, such as a response the SDK does not expect
    ├── Infisical::SDK::Error::Validation        bad arguments, nothing was sent
    ├── Infisical::SDK::Error::Network           no response from the server
    ├── Infisical::SDK::Error::Request           the server returned an error status
    └── Infisical::SDK::Error::ApprovalRequired  the change is waiting on an approval

Loading this module loads every subclass.

=head1 ATTRIBUTES

=head2 message

A description of what went wrong.

=head2 file, line

Where in your code the failing call was made.

=head1 METHODS

=head2 throw

    Infisical::SDK::Error->throw( message => 'Something broke' );
    Infisical::SDK::Error->throw('Something broke');

Constructs the exception and dies with it.

=head2 as_string

The text the exception stringifies to.

=cut
