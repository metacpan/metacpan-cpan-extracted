use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::AppConfiguration::SyncToken :isa(Azure::SDK::Core::Policy) {
    field %tokens;

    method send ($context, $request, $next) {
        my $header = join ',', map { $tokens{$_}{raw} } sort keys %tokens;
        $request->set_header('Sync-Token', $header) if length $header;

        my $response = $next->($context, $request);
        $self->_add_tokens($response->header('sync-token'));
        return $response;
    }

    method _add_tokens ($header) {
        return unless defined $header && !ref $header;

        for my $raw (split /,/, $header) {
            $raw =~ s/\A\s+|\s+\z//g;
            my $sequence_at = index($raw, ';sn=');
            next if $sequence_at < 1;

            my $id_and_value = substr($raw, 0, $sequence_at);
            my $sequence = substr($raw, $sequence_at + 4);
            my $equals_at = index($id_and_value, '=');
            next if $equals_at < 1 || $sequence !~ /\A\d+\z/;

            my $id = substr($id_and_value, 0, $equals_at);
            $sequence =~ s/\A0+(?=\d)//;
            next if exists $tokens{$id}
                && !_sequence_is_newer($sequence, $tokens{$id}{sequence});
            $tokens{$id} = {
                raw      => $raw,
                sequence => $sequence,
            };
        }
    }

    sub _sequence_is_newer ($candidate, $existing) {
        return 1 if length($candidate) > length($existing);
        return 0 if length($candidate) < length($existing);
        return $candidate gt $existing;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::SyncToken - App Configuration consistency policy

=head1 DESCRIPTION

Captures synchronization tokens returned by App Configuration, retains the
highest sequence number for each token ID, and sends all retained tokens on
subsequent requests made by the client.

=head1 CONSTRUCTOR

=head2 new

Creates an empty client-local synchronization-token cache.

=head1 METHODS

=head2 send

Implements L<Azure::SDK::Core::Policy>. Adds retained tokens to the request,
invokes the next pipeline stage, then merges tokens from its response. Tokens
from non-success HTTP responses are retained because Core normalizes errors
after the policy pipeline returns.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>, L<Azure::SDK::Core::Policy>

=cut