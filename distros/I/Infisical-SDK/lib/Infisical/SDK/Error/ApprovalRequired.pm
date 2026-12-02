package Infisical::SDK::Error::ApprovalRequired;

use Moo;
use Types::Standard qw(HashRef);

extends 'Infisical::SDK::Error';

has approval => ( is => 'ro', isa => HashRef, required => 1 );

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Error::ApprovalRequired - A change is waiting on an approval

=head1 SYNOPSIS

    my $secret = eval { $infisical->secrets->update(%args) };
    if ( ref $@ && $@->isa('Infisical::SDK::Error::ApprovalRequired') ) {
        say 'Waiting on approval request ', $@->approval->{slug};
    }

=head1 DESCRIPTION

Thrown by L<Infisical::SDK::Secrets/create> and
L<Infisical::SDK::Secrets/update> when the folder is protected by a change
approval policy. The change was not applied: Infisical opened an approval
request instead, and applies the change once the request is approved.

=head1 ATTRIBUTES

=head2 approval

The approval request Infisical created, as a hash reference with keys such
as C<id>, C<slug> and C<status>.

See L<Infisical::SDK::Error> for the attributes every exception has.

=cut
