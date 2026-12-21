package Mail::Milter::Authentication::Handler::DKIM2Verify;
use 5.20.0;
use strict;
use warnings;
use Mail::Milter::Authentication::Pragmas;
# ABSTRACT: Handler class for DKIM2 signature verification
our $VERSION = '0.39';
use base 'Mail::Milter::Authentication::Handler';

use Mail::DKIM2::Common qw(extract_mi_version parse_mime);
use Mail::DKIM2::Key qw(parse_dkim_pubkey);
use Mail::DKIM2::Verifier;
use Mail::DKIM2::MessageInstance;
use Mail::DKIM2::MessageStore;
use Email::MIME;
use Crypt::PRNG qw(random_bytes);

sub default_config {
    return {
        'hide_none'            => 0,
        'extra_properties'     => 0,
        'dns_overrides'        => undef,  # path to dns.json for testing
        'add_message_instance' => 1,      # compute and add MI header on inbound
        'snapshot_directory'   => undef,  # store message snapshots for egress diffing
        'ignore_header_prefixes' => [],   # our own fields, hashed by neither end (IgnorePrefixes)
        'check_envelope'       => 1,      # -12 section 14.4: MAIL FROM/RCPT TO against the top signature
        'accept_localpass'     => [],     # d= whose Null Recipes are accepted (-12 section 13.1)
    };
}

# The handler's configuration with default_config() filled in for every
# option left out (or undef); an explicit 0 still wins. The framework does
# not merge default_config() at runtime -- it only uses it to generate a
# sample config -- so without this add_message_instance, documented as on
# by default, was off unless set.
sub _config {
    my ($self) = @_;
    my $given    = $self->handler_config() || {};
    my $defaults = default_config();
    return { %$given, map { $_ => $given->{$_} // $defaults->{$_} } keys %$defaults };
}

sub register_metrics {
    return {
        'dkim2_verify_total' => 'The number of emails processed for DKIM2 verification',
    };
}

sub envfrom_callback {
    my ( $self, $env_from ) = @_;
    $self->{'failmode'}    = 0;
    $self->{'headers'}     = [];
    $self->{'body'}        = [];
    $self->{'has_dkim2'}   = 0;
    $self->{'has_mi'}      = 0;
    $self->{'carry'}       = q{};
    $self->{'env_from'}    = $env_from;
    $self->{'env_rcpt'}    = [];
    $self->destroy_object('dkim2_verifier');
}

sub envrcpt_callback {
    my ( $self, $env_to ) = @_;
    push @{ $self->{'env_rcpt'} }, $env_to;
}

sub header_callback {
    my ( $self, $header, $value, $original ) = @_;
    return if $self->{'failmode'};
    my $EOL = "\015\012";
    my $chunk = $original . $EOL;
    $chunk =~ s/\015?\012/$EOL/g;
    push @{$self->{'headers'}}, $chunk;

    if ( lc($header) eq 'dkim2-signature' ) {
        $self->{'has_dkim2'} = 1;
    }
    elsif ( lc($header) eq 'message-instance' ) {
        $self->{'has_mi'} = 1;
    }
}

sub eoh_callback {
    my ($self) = @_;
    return if $self->{'failmode'};
    my $config = $self->_config();

    unless ( $self->{'has_dkim2'} ) {
        $self->metric_count( 'dkim2_verify_total', { 'result' => 'none' } );
        $self->dbgout( 'DKIM2Result', 'No DKIM2-Signature headers', LOG_DEBUG );
        unless ( $config->{'hide_none'} ) {
            my $header = Mail::AuthenticationResults::Header::Entry->new()->set_key( 'dkim2' )->safe_set_value( 'none' );
            $header->add_child( Mail::AuthenticationResults::Header::Comment->new()->safe_set_value( 'no signatures found' ) );
            $self->add_auth_header( $header );
        }
        delete $self->{'headers'};
        return;
    }

    my $verifier;
    eval {
        # -12 section 14.4: the envelope this message arrived with must match
        # its top signature, or a message signed for one recipient verifies
        # when replayed to another.
        my @envelope = $self->_config()->{'check_envelope'} ? (
            MailFrom => $self->{'env_from'} // '<>',
            RcptTo   => [ @{ $self->{'env_rcpt'} || [] } ],
        ) : ();
        $verifier = Mail::DKIM2::Verifier->new(
            IgnorePrefixes => $self->_config()->{'ignore_header_prefixes'},
            AcceptLocalPass => $self->_config()->{'accept_localpass'},
            @envelope,
        );
        $self->_setup_pubkey_callback($verifier);
        $self->set_object('dkim2_verifier', $verifier, 1);
    };
    if ( my $error = $@ ) {
        $self->handle_exception( $error );
        $self->log_error( 'DKIM2 Setup Error ' . $error );
        $self->{'failmode'} = 1;
        $self->_check_error( $error );
        $self->metric_count( 'dkim2_verify_total', { 'result' => 'error' } );
        delete $self->{'headers'};
        return;
    }

    eval {
        $verifier->PRINT( join q{},
            @{ $self->{'headers'} },
            "\015\012",
        );
    };
    if ( my $error = $@ ) {
        $self->handle_exception( $error );
        $self->log_error( 'DKIM2 Headers Error ' . $error );
        $self->{'failmode'} = 1;
        $self->_check_error( $error );
        $self->metric_count( 'dkim2_verify_total', { 'result' => 'error' } );
    }

    $self->{'carry'} = q{};

    # The verifier hashes the body as it arrives and keeps none of it. Keep
    # a copy only for what _add_mi_and_store builds from it: a snapshot, or
    # a first Message-Instance.
    $self->{'keep_body'} = $config->{'add_message_instance'}
        && ( $config->{'snapshot_directory'} || !$self->{'has_mi'} );
}

sub body_callback {
    my ( $self, $body_chunk ) = @_;
    return if $self->{'failmode'};
    return unless $self->{'has_dkim2'};
    # The verifier may already have its result from the headers.
    my $verifier = $self->get_object('dkim2_verifier');
    return if $verifier->stopped;
    my $EOL = "\015\012";

    my $chunk;
    if ( $self->{'carry'} ne q{} ) {
        $chunk = $self->{'carry'} . $body_chunk;
        $self->{'carry'} = q{};
    }
    else {
        $chunk = $body_chunk;
    }

    if ( substr( $chunk, -1 ) eq "\015" ) {
        $self->{'carry'} = "\015";
        $chunk = substr( $chunk, 0, -1 );
    }

    $chunk =~ s/\015?\012/$EOL/g;

    push @{$self->{'body'}}, $chunk if $self->{'keep_body'};

    eval {
        $verifier->PRINT( $chunk );
    };
    if ( my $error = $@ ) {
        $self->handle_exception( $error );
        $self->log_error( 'DKIM2 Body Error ' . $error );
        $self->{'failmode'} = 1;
        $self->_check_error( $error );
        $self->metric_count( 'dkim2_verify_total', { 'result' => 'error' } );
    }
}

sub eom_callback {
    my ($self) = @_;

    # X-DKIM2-Snapshot names a snapshot this host took of the message; one
    # that arrives from outside means nothing and is removed, whatever else
    # happens to the message.
    $self->_strip_snapshot_header();

    return unless $self->{'has_dkim2'};
    return if $self->{'failmode'};

    my $config = $self->_config();
    my $verifier = $self->get_object('dkim2_verifier');

    eval {
        $verifier->PRINT( $self->{'carry'} );
        $verifier->CLOSE();
        $self->check_timeout();

        my $result = $verifier->result;
        my $detail = $verifier->result_detail;

        $self->metric_count( 'dkim2_verify_total', { 'result' => $result } );
        $self->dbgout( 'DKIM2Result', $detail, LOG_DEBUG );

        my $header = Mail::AuthenticationResults::Header::Entry->new()->set_key( 'dkim2' )->safe_set_value( $result );
        if ( my $details = $verifier->details ) {
            $header->add_child( Mail::AuthenticationResults::Header::Comment->new()->safe_set_value( $details ) );
        }

        # draft-gondwana-dkim2-authres-03 section 4: header.d is the
        # Originator's Signing Domain (the i=1 signature's d=), header.i the
        # i= of the signature a failure is attributed to.
        my $origin = $verifier->chain->signature(1);
        if ( $origin && length( $origin->domain // '' ) ) {
            $header->add_child( Mail::AuthenticationResults::Header::SubEntry->new()->set_key( 'header.d' )->safe_set_value( $origin->domain ) );
        }
        if ( defined( my $failed = $verifier->failure_sequence ) ) {
            $header->add_child( Mail::AuthenticationResults::Header::SubEntry->new()->set_key( 'header.i' )->safe_set_value( $failed ) );
        }

        $self->add_auth_header( $header );

        # Compute and add Message-Instance header, then store snapshot
        if ( $result =~ /\A(?:pass|localpass)\z/ && $config->{'add_message_instance'} ) {
            $self->_add_mi_and_store();
        }
    };
    if ( my $error = $@ ) {
        $self->handle_exception( $error );
        $self->log_error( 'DKIM2 EOM Error ' . $error );
        $self->{'failmode'} = 1;
        $self->_check_error( $error );
        $self->metric_count( 'dkim2_verify_total', { 'result' => 'error' } );
    }
}

sub _add_mi_and_store {
    my ($self) = @_;
    my $config = $self->_config();

    eval {
        my $EOL = "\015\012";
        my $message_data = join(q{}, grep { !/\AX-DKIM2-Snapshot[ \t]*:/i } @{$self->{'headers'}})
                         . $EOL
                         . join(q{}, @{$self->{'body'}});

        my $msg = parse_mime($message_data);
        my @mi_headers = $msg->header_raw('Message-Instance');
        my $mi_value;
        my $snapshot;

        if ( @mi_headers ) {
            # Case 2: Message has existing MI header(s).
            # The topmost MI must match current content (already verified
            # by the DKIM2 chain check).  Use it as the snapshot key.
            # Only the snapshot needs it: with no snapshot_directory there
            # is nothing to store, so skip the verify entirely.
            return unless $config->{'snapshot_directory'};
            my $mi_ver = Mail::DKIM2::MessageInstance->verify($msg,
                IgnorePrefixes => $config->{'ignore_header_prefixes'});
            unless ( $mi_ver ) {
                # This shouldn't happen after successful DKIM2 verification
                $self->log_error( 'DKIM2MI: MI headers present but none match current content' );
                return;
            }
            my %mi_by_v = map { (extract_mi_version($_) || 0) => $_ } @mi_headers;
            $mi_value = $mi_by_v{$mi_ver};
            $snapshot = $message_data;
            $self->dbgout( 'DKIM2MI', "Existing MI m=$mi_ver matches, using as snapshot key", LOG_DEBUG );
        }
        else {
            # Case 1: No MI headers — first entry into DKIM2 ecosystem.
            # Compute MI m=1 and prepend it.
            my $mi = Mail::DKIM2::MessageInstance->calculate($msg, undef,
                IgnorePrefixes => $config->{'ignore_header_prefixes'});
            $mi_value = $mi->as_header_value;
            $self->prepend_header( 'Message-Instance', $mi_value );
            $snapshot = "Message-Instance: $mi_value$EOL" . $message_data;
            $self->dbgout( 'DKIM2MI', "Added Message-Instance m=" . ($mi->get_tag('m') || '?'), LOG_DEBUG );
        }

        # Keep the snapshot under a fresh random token and name it on the
        # message (X-DKIM2-Snapshot), so the outbound signer can describe what
        # local processing changes -- against this message's own snapshot,
        # never one found by Message-Instance value (a replayed instance over
        # an edited body would find a different message's).
        if ( $config->{'snapshot_directory'} && $mi_value ) {
            my $store = Mail::DKIM2::MessageStore->new(
                directory => $config->{'snapshot_directory'},
            );
            my $token = unpack('H*', random_bytes(16));
            $store->store("X-DKIM2-Snapshot:$token", $snapshot);
            $self->prepend_header( 'X-DKIM2-Snapshot', $token );
            $self->dbgout( 'DKIM2Snapshot', "Stored snapshot $token", LOG_DEBUG );
        }
    };
    if ( my $error = $@ ) {
        $self->handle_exception( $error );
        $self->log_error( 'DKIM2 MI/Snapshot Error ' . $error );
    }
}

# Remove every X-DKIM2-Snapshot field the message arrived with (last first,
# by index among the fields as received).
sub _strip_snapshot_header {
    my ($self) = @_;
    my $n = grep { /\AX-DKIM2-Snapshot[ \t]*:/i } @{ $self->{'headers'} || [] };
    $self->change_header( 'X-DKIM2-Snapshot', $_, q{} ) for reverse 1 .. $n;
}

sub close_callback {
    my ( $self ) = @_;
    delete $self->{'failmode'};
    delete $self->{'headers'};
    delete $self->{'body'};
    delete $self->{'carry'};
    delete $self->{'keep_body'};
    delete $self->{'has_dkim2'};
    delete $self->{'has_mi'};
    delete $self->{'env_from'};
    delete $self->{'env_rcpt'};
    $self->destroy_object('dkim2_verifier');
}

sub _setup_pubkey_callback {
    my ( $self, $verifier ) = @_;
    my $config = $self->_config();

    # If dns_overrides is set (testing), load keys from that JSON file
    if ( $config->{'dns_overrides'} ) {
        my $dns_data = JSON::decode_json( File::Slurp::read_file($config->{'dns_overrides'}) );
        $verifier->set_pubkey_callback(sub {
            my ($signature, $idx) = @_;
            $idx //= 0;
            my $sel = $signature->selector($idx);
            my $dom = $signature->domain;
            my $key_txt = $dns_data->{$dom}{"$sel._domainkey"}[0][1];
            return parse_dkim_pubkey($key_txt);
        });
    }
    else {
        # Real DNS through the milter's own resolver (so its timeouts and
        # caching apply). The library classifies the answer: no record is
        # permerror, anything transient is temperror.
        $verifier->resolver( $self->get_object('resolver') );
    }
}

sub _check_error {
    my ( $self, $error ) = @_;
    if ( $error =~ /^DNS error: query timed out/
            or $error =~ /^DNS query timeout/
    ){
        $self->log_error( 'Temp DKIM2 Error - ' . $error );
        my $header = Mail::AuthenticationResults::Header::Entry->new()->set_key( 'dkim2' )->safe_set_value( 'temperror' );
        $header->add_child( Mail::AuthenticationResults::Header::Comment->new()->safe_set_value( 'dns timeout' ) );
        $self->add_auth_header( $header );
    }
    elsif ( $error =~ /^DNS error: SERVFAIL/ ){
        $self->log_error( 'Temp DKIM2 Error - ' . $error );
        my $header = Mail::AuthenticationResults::Header::Entry->new()->set_key( 'dkim2' )->safe_set_value( 'temperror' );
        $header->add_child( Mail::AuthenticationResults::Header::Comment->new()->safe_set_value( 'dns servfail' ) );
        $self->add_auth_header( $header );
    }
    else {
        $self->log_error( 'DKIM2 Error - ' . $error );
        my $header = Mail::AuthenticationResults::Header::Entry->new()->set_key( 'dkim2' )->safe_set_value( 'temperror' );
        $self->add_auth_header( $header );
    }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Mail::Milter::Authentication::Handler::DKIM2Verify - Handler class for DKIM2 signature verification

=head1 DESCRIPTION

Verifies DKIM2 signatures and Chain of Custody on inbound email, adding
Authentication-Results headers with the verification outcome.

This module implements draft-ietf-dkim-dkim2-spec-12; see L<Mail::DKIM2/STATUS>
for what that means for the wire format and the API, and
L<Mail::DKIM2/CONVENTIONS> for the option, input and error conventions every
module here follows.

=head1 CONFIGURATION

    "DKIM2Verify" : {
        "hide_none"            : 0,      | Hide auth line if result is 'none'
        "extra_properties"     : 0,      | Add extra properties to auth results
        "dns_overrides"        : null,   | Path to dns.json for testing
        "add_message_instance" : 1,      | Compute and add MI header on inbound
        "snapshot_directory"   : null,    | Store message snapshots for egress diffing
        "check_envelope"       : 1,       | MAIL FROM/RCPT TO must match the top signature
        "accept_localpass"     : []       | d= whose Null Recipes are accepted
    }

C<accept_localpass> (new in 0.38) lists the signing domains whose Null
Recipes this host accepts (draft -12 section 13.1). A message that verifies
and has a Null Recipe under a signature is C<localpass> when every domain
that set one is listed, and gets a Message-Instance and a snapshot as a
C<pass> does. With a domain that is not listed it is C<permerror>.

With C<check_envelope> on (the default) the SMTP envelope must match the top
DKIM2-Signature (-12 section 14.4): MAIL FROM equal to its C<mf=> and every
RCPT TO in its C<rt=>, or the result is C<fail>. Without that a message
signed for one recipient verifies when replayed to another. Set it to 0 only
on an internal hop behind one that has checked the envelope the message
arrived with.

When C<add_message_instance> is enabled, the handler computes a Message-Instance
header after successful DKIM2 verification and prepends it to the message.

When C<snapshot_directory> is also set, the full message (with the new MI header,
or as it arrived when its top Message-Instance already matched) is stored to
disk under a random token, and the token is prepended as an
C<X-DKIM2-Snapshot> field.  The DKIM2Sign handler finds the snapshot through
that token, and only through it, to compute a diff-based MI when the message
leaves the system, capturing any modifications made during local processing.
Any C<X-DKIM2-Snapshot> a message arrives with is removed (through the
framework's C<change_header()>), whether or not it is DKIM2-signed.  Run
DKIM2Verify and DKIM2Sign in separate instances, as for C<dkim2-milter>.

=head1 CALLBACKS

=head2 default_config()

Returns the default configuration hash for this handler. The handler
applies these itself to any option the configuration leaves out (the
authentication_milter framework does not), so C<add_message_instance> is
on unless set to 0.

=head2 register_metrics()

Returns the metrics hash for this handler (C<dkim2_verify_total>).

=head2 envfrom_callback($env_from)

Resets per-message state and records the envelope sender.

=head2 envrcpt_callback($env_to)

Records an envelope recipient, for the C<check_envelope> comparison.

=head2 header_callback($header, $value, $original)

Collects each header line and notes whether any DKIM2-Signature headers
are present.

=head2 eoh_callback()

Called at end of headers.  If DKIM2-Signature headers were seen, creates a
L<Mail::DKIM2::Verifier>, sets up the public key callback, and feeds the
collected headers.  If no signatures were found, adds a C<dkim2=none>
Authentication-Results header.

=head2 body_callback($body_chunk)

Feeds body data to the verifier, normalizing line endings to CRLF. The
verifier hashes it as it arrives and keeps none of it; the handler keeps a
copy only when C<add_message_instance> has something to build from it: a
snapshot to store, or a first Message-Instance to compute.

=head2 eom_callback()

Finalizes verification.  Calls C<CLOSE()> on the verifier, adds an
Authentication-Results header with the outcome, and (if verification passed
and configured) computes a Message-Instance header and stores a message
snapshot.

=head2 close_callback()

Cleans up per-message state and destroys the verifier object.

=head1 AUTHOR

Bron Gondwana E<lt>brong@fastmailteam.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2025-2026 Fastmail Pty Ltd.  This is free software; you can
redistribute it and/or modify it under the same terms as Perl itself.

=cut
