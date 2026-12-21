package Mail::DKIM2::DSN;
use strict;
use warnings;

our $VERSION = '0.39';

use Email::MIME;
use Carp;
use List::Util qw(max);

use Mail::DKIM2::Util ();
use Mail::DKIM2::Common qw(parse_mime extract_mi_version);
use Mail::DKIM2::Address qw(domain_of relaxed_domain_match);
use Mail::DKIM2::MessageInstance;
use Mail::DKIM2::Signature;
use Mail::DKIM2::Signer;
use Mail::DKIM2::Verifier;

# Mail::DKIM2::DSN - propagate a DKIM2-signed DSN upstream (RFC 6522 DSN
# structure; DKIM2 -12 §16.3 propagation procedure).
#
# When a Forwarder receives a Delivery Status Notification for a message it
# forwarded, it may propagate that DSN back towards the original sender. The
# propagated DSN is a *new* message: the Forwarder rebuilds the enclosed
# original to the state it was in when forwarded outward (undoing its own
# Message-Instance modification and removing the DKIM2-Signature and
# Message-Instance it added), then re-signs the whole DSN with MAIL FROM <>
# so that it carries exactly one Message-Instance and one DKIM2-Signature.

# Return the highest-sequence DKIM2-Signature (parsed) of an Email::MIME msg.
sub _top_sig {
    my ($msg) = @_;
    my @sigs = map { Mail::DKIM2::Signature->parse($_) } $msg->header_raw('DKIM2-Signature');
    return unless @sigs;
    my ($top) = sort { $b->sequence <=> $a->sequence } @sigs;
    return $top;
}

# Remove the Forwarder's hop from an Email::MIME: the highest-sequence
# DKIM2-Signature, and then any nd= signature left on top, since a §12.3
# bridge belongs to the hop it was made for and an nd= signature is never
# valid as the top of a chain. (header_filter mishandles long folded values,
# so filter on header_raw and re-set the survivors.)
sub _strip_top_sig {
    my ($msg) = @_;
    my @sigs = $msg->header_raw('DKIM2-Signature');
    return unless @sigs;
    my @parsed = sort { $a->[1]->sequence <=> $b->[1]->sequence }
                 map  { [ $_, Mail::DKIM2::Signature->parse($_) ] } @sigs;
    my $maxi = $parsed[-1][1]->sequence;
    pop @parsed;
    while (@parsed) {
        my $nd = $parsed[-1][1]->next_domain;
        last unless defined $nd && length $nd;
        pop @parsed;
    }
    $msg->header_raw_set('DKIM2-Signature', map { $_->[0] } @parsed);
    return $maxi;
}

# Extract the Email::MIME of the embedded original from a message/rfc822 (or
# text/rfc822-headers) part.
sub _embedded {
    my ($part) = @_;
    my @sub = $part->subparts;
    return $sub[0] if @sub;
    return parse_mime($part->body);
}

# Re-sign a rebuilt/created DSN as a NEW message: prepend one Message-Instance
# (v=1) and one DKIM2-Signature (the supplied signer is configured with
# MailFrom => '<>'). Returns the final raw message.
sub _sign_as_new {
    my ($signer, $dsn) = @_;
    my $dsn_text = $dsn->as_string;
    $dsn_text =~ s/\r?\n/\r\n/g;
    my $mi = Mail::DKIM2::MessageInstance->calculate(parse_mime($dsn_text));
    my $with_mi = "Message-Instance: " . $mi->as_string . "\r\n" . $dsn_text;
    $signer->PRINT($with_mi);
    $signer->CLOSE;
    croak "DSN not signed: " . ($signer->result_detail // 'no result')
        unless ($signer->result // '') eq 'signed';
    my $sig_hdr = $signer->as_string;
    $sig_hdr =~ s/\r?\n$//;
    return $sig_hdr . "\r\n" . $with_mi;
}

# Build a text/rfc822-headers embedded-original part: the headers only (no
# body) of $orig, an Email::MIME. Used by propagate() when the original body
# is unrecoverable (a "null Recipe" upstream) and so must not be carried.
sub _headers_only_part {
    my ($orig) = @_;
    return Email::MIME->create(
        attributes => { content_type => 'text/rfc822-headers', encoding => '7bit' },
        body => $orig->header_obj->as_string,
    );
}

# Build the multipart/report Content-Type (with report-type) by reading the
# boundary Email::MIME chose for a freshly-created multipart object.
sub _set_report_type {
    my ($msg) = @_;
    my $ct = $msg->header('Content-Type') // '';
    return if $ct =~ /report-type=/i;
    $ct =~ s{^(multipart/report)}{$1; report-type=delivery-status}i;
    $msg->header_str_set('Content-Type', $ct);
}

# may_generate(Message => $raw, PubkeyCallback|Resolver, SkipTimestampCheck):
# whether a DSN may be sent for this message at all (-12 section 16): its
# top DKIM2-Signature's mf= is not <>, and it is Provisionally Verified
# (section 13.2: the top signature is correct and the top Message-Instance
# matches). Returns ($ok, $why); $why says what is missing.
sub may_generate {
    my ($class, %args) = @_;
    Mail::DKIM2::Util::check_options("$class->may_generate", \%args,
        qw(Domain Message PubkeyCallback Resolver SkipTimestampCheck));
    my $raw = $args{Message} // croak "may_generate: need Message";
    (my $text = $raw) =~ s/\r?\n/\r\n/g;
    my $top = eval { _top_sig(parse_mime($text)) };
    die $@ if ref $@;
    return (0, 'the message has no DKIM2-Signature, so it is not Provisionally Verified')
        unless $top;
    my $mf = $top->mail_from;
    return (0, 'the top DKIM2-Signature mf= is <>, so no DSN may be sent')
        if !defined $mf || $mf =~ /\A<\s*>\z/;
    my $v = Mail::DKIM2::Verifier->new(AcceptAnyLocalPass => 1,
        map { exists $args{$_} ? ($_ => $args{$_}) : () } qw(PubkeyCallback Resolver));
    $v->skip_timestamp_check(1) if $args{SkipTimestampCheck};
    $v->load($text);
    return (0, 'the message is not Provisionally Verified ('
             . ($v->details // $v->result) . ')')
        unless $v->provisionally_verified;
    # -12 sections 7.1 item 4, 16.2: the DSN's d= MUST relaxed-match a
    # recipient in the reported message's top rt= -- the same test a
    # receiver makes of it (_check_alignment) -- or it is a forgery to them.
    if (defined $args{Domain}) {
        my ($aligned, $detail) = _check_alignment(
            Mail::DKIM2::Signature->new(Domain => $args{Domain}), $top);
        return (0, $detail) unless $aligned eq 'pass';
    }
    return (1, undef);
}

# Generate a fresh DKIM2-signed DSN for an inbound message, sent back to the
# original sender (RFC 6522 three-part multipart/report structure; DKIM2
# -12 §16.1). Used by the reflector-dsn address, which
# bounces every message regardless of whether it arrived DKIM2-signed.
#
# Args: Message (inbound message), Signer (MailFrom => '<>'), To (envelope
# sender to bounce to; if omitted, the top DKIM2-Signature's mf=, never the
# From: header field), ReportingMTA, Status, Reason.
sub generate {
    my ($class, %args) = @_;
    Mail::DKIM2::Util::check_options("$class->generate", \%args,
        qw(Message Signer To ReportingMTA Status Reason FinalRecipient
           PubkeyCallback Resolver SkipTimestampCheck));
    my $raw    = $args{Message}    or croak "generate: need Message";
    my $signer = $args{Signer} or croak "generate: need Signer";
    my $mta    = $args{ReportingMTA} // 'dkim2.com';
    my $status = $args{Status}        // '5.7.1';
    my $reason = $args{Reason}        // 'message rejected by reflector-dsn (demo bounce)';

    # -12 section 16: never for a message with a null top mf=, nor for one
    # that is not Provisionally Verified.
    my ($may, $why) = $class->may_generate(Message => $raw, Domain => $signer->{Domain},
        map { exists $args{$_} ? ($_ => $args{$_}) : () }
            qw(PubkeyCallback Resolver SkipTimestampCheck));
    croak "generate: not sending a DSN: $why" unless $may;

    my $orig = parse_mime($raw);

    # Where to send the bounce: the explicit envelope sender, else the top
    # signature's mf= (section 16). Never the From: header field.
    my $to = $args{To};
    if (!defined $to || !length $to || $to eq '<>') {
        $to = _top_sig($orig)->mail_from;
    }

    my $final_rcpt = $args{FinalRecipient} // $orig->header('To') // $to;

    # Part 1: human-readable explanation.
    my $human = Email::MIME->create(
        attributes => { content_type => 'text/plain', charset => 'UTF-8', encoding => '7bit' },
        body_str => "This is a DKIM2 demonstration Delivery Status Notification.\n\n"
                  . "Your message was received by the reflector-dsn address and a\n"
                  . "DKIM2-signed DSN has been returned to you.\n\n"
                  . "Reason: $reason\n",
    );

    # Part 2: machine-readable delivery status.
    my $ds = Email::MIME->create(
        attributes => { content_type => 'message/delivery-status', encoding => '7bit' },
        body => "Reporting-MTA: dns; $mta\r\n"
              . "\r\n"
              . "Final-Recipient: rfc822; $final_rcpt\r\n"
              . "Action: failed\r\n"
              . "Status: $status\r\n"
              . "Diagnostic-Code: smtp; $status $reason\r\n",
    );

    # Part 3: the original message.
    my $orig_part = Email::MIME->create(
        attributes => { content_type => 'message/rfc822', encoding => '7bit' },
        body => $orig->as_string,
    );

    # Use verbatim `header` (not `header_str`) for these plain-ASCII fields:
    # header_str runs the address encoder, which warns "empty host portion" on
    # a bare addr-spec in some Email::MIME versions. The values are already
    # well-formed, so emit them as-is.
    my $dsn = Email::MIME->create(
        attributes => { content_type => 'multipart/report', encoding => '7bit' },
        header => [
            # The signer's own address: -12 section 11 requires a From
            # Authentic for this, the DSN's i=1 signature.
            From    => "Mail Delivery System <postmaster\@$signer->{Domain}>",
            To      => $to,
            Subject => 'Delivery Status Notification (Failure)',
        ],
        parts => [ $human, $ds, $orig_part ],
    );
    _set_report_type($dsn);

    # The new DSN's envelope is MAIL FROM <> RCPT TO <bounce destination>.
    $signer->{MailFrom} = '<>';
    $signer->{RcptTo}   = [$to];
    return { raw => _sign_as_new($signer, $dsn), send_to => $to };
}

# Parse a raw DSN and validate the RFC 6522 three-part multipart/report
# structure: part[0] is human-readable text, one part is machine-readable
# delivery-status, and one part is the returned original (message/rfc822 or,
# when the body is unrecoverable, text/rfc822-headers). A bare part count is
# not enough -- e.g. a report with two text/plain parts and an embedded
# original would pass a ">=3" check without being a valid DSN.
# Returns ($dsn, $orig_idx, $orig_part); croaks with $who as the prefix.
sub _parse_report {
    my ($raw, $who) = @_;
    my $dsn = parse_mime($raw);
    my $ct = $dsn->content_type // '';
    croak "$who: not a multipart/report DSN" unless $ct =~ m{multipart/report}i;

    my @parts = $dsn->subparts;
    croak "$who: DSN must have at least three parts" unless @parts >= 3;

    my $part0_ct = $parts[0]->content_type // '';
    croak "$who: DSN part 1 is not human-readable text (text/plain)"
        unless $part0_ct =~ m{^text/plain}i;

    my $has_delivery_status = grep { ($_->content_type // '') =~ m{^message/delivery-status}i } @parts;
    croak "$who: DSN has no message/delivery-status part"
        unless $has_delivery_status;

    my ($orig_idx, $orig_part);
    for my $i (0 .. $#parts) {
        my $pct = $parts[$i]->content_type // '';
        if ($pct =~ m{^message/rfc822}i || $pct =~ m{^text/rfc822-headers}i) {
            $orig_idx = $i; $orig_part = $parts[$i]; last;
        }
    }
    croak "$who: no embedded original message part" unless defined $orig_idx;
    return ($dsn, $orig_idx, $orig_part);
}

# Return the LOWEST-sequence DKIM2-Signature (parsed) of an Email::MIME msg.
# For a DSN that is the signature of the system that generated it: §16.3
# makes a DSN a new message with exactly one signature, and if that DSN is
# itself forwarded onwards, i=1 is still its originator.
sub _origin_sig {
    my ($msg) = @_;
    my @sigs = map { Mail::DKIM2::Signature->parse($_) } $msg->header_raw('DKIM2-Signature');
    return unless @sigs;
    my ($bottom) = sort { $a->sequence <=> $b->sequence } @sigs;
    return $bottom;
}

# -12 §16.4 point 1: "The DSN's DKIM2-Signature will have a signing
# domain that is aligned with the recipient of the message that is being
# returned. The recipient's address is located in the rt= tag of the last
# (highest i= tag) DKIM2-Signature in the returned message."
#
# This is the check that says the bounce came from the place we handed the
# message to, and it is worth nothing unless the DSN's own signature has been
# verified -- anyone can write d=. authenticate() therefore verifies the DSN
# as well, and only compares the d= it has proved.
#
# The direction is §7.2's: labels come off the left of the ADDRESS domain, so
# d= may be equal to or a parent of the rt= domain, never a child of it. A
# system with a dedicated bounce domain signs as its organizational domain
# (d=example.com) and puts the bounce address on the subdomain
# (<...@bounces.example.com>) -- the subdomain belongs in the address, not in
# the signing domain -- so nothing legitimate needs the other direction.
#
# Returns ('pass'|'fail'|'none', $detail).
sub _check_alignment {
    my ($dsn_sig, $orig_top) = @_;
    return ('none', 'DSN carries no DKIM2-Signature of its own') unless $dsn_sig;

    my $d = $dsn_sig->domain // '';
    return ('none', 'DSN signature has no d=') unless length $d;

    my $rt = $orig_top ? $orig_top->rcpt_to : undef;
    my @rts = ref($rt) eq 'ARRAY' ? @$rt : (defined $rt ? ($rt) : ());
    return ('none', "returned message's top signature has no rt= to align with")
        unless @rts;

    for my $r (@rts) {
        my ($rd, $literal) = domain_of($r);
        next unless $rd && !$literal;
        return ('pass', "DSN d=$d is aligned with rt= $r")
            if relaxed_domain_match($rd, $d);
    }
    return ('fail', "DSN d=$d is not aligned with the returned message's rt= ("
                  . join(', ', @rts) . ')');
}

# Authenticate an inbound DSN before propagating it (-12 §16.4):
#
#   * the returned original's DKIM2 chain must verify, from its headers alone
#     when the DSN carries only headers (point 3);
#   * the DSN's own signature must verify, and its d= must be aligned with the
#     rt= of the returned original's top signature -- i.e. the bounce came
#     from the system the message was handed to (point 1);
#   * deciding whether that top signature is one the CALLER made (d= and mf=)
#     is left to the caller (point 2), since only it knows its own domains.
#
# A DSN that carries no DKIM2-Signature at all is not what §16.4 is about
# ("When a system receives a DKIM2 signed DSN"), so it is reported as
# dsn_result 'none' with alignment 'none' rather than failed: a caller that
# wants to insist on a signed DSN can require them, and one still handling
# legacy bounces can see that this was one.
#
# Args: raw (the DSN), pubkey_callback (as for Verifier), and optionally
# skip_timestamp_check. Returns a hashref:
#   ok               1 iff every check above that could run did pass
#   result, details  the returned original's Verifier verdict
#   top              the returned original's highest DKIM2-Signature, if any
#   dsn_result,
#   dsn_details      the DSN's own Verifier verdict ('none' if unsigned)
#   dsn_sig          the DSN's originating (i=1) DKIM2-Signature, if any
#   alignment,
#   alignment_detail point 1: 'pass', 'fail' or 'none' (not checkable)
#   headers_only     the DSN carried header fields only
#   embedded         the returned original as an Email::MIME
# Croaks, as propagate does, when the message is not an RFC 6522 DSN.
sub authenticate {
    my ($class, %args) = @_;
    Mail::DKIM2::Util::check_options("$class->authenticate", \%args,
        qw(Message PubkeyCallback Resolver SkipTimestampCheck));
    my $raw = $args{Message} or croak "authenticate: need Message";
    # The keys: PubkeyCallback, else the verifier's own DNS fetch through
    # Resolver (one is made if none is given).
    my %key_source = map { exists $args{$_} ? ($_ => $args{$_}) : () }
        qw(PubkeyCallback Resolver);

    my (undef, undef, $orig_part) = _parse_report($raw, 'authenticate');
    my $headers_only = ($orig_part->content_type // '') =~ m{text/rfc822-headers}i;
    my $embedded = _embedded($orig_part);
    my $top = _top_sig($embedded);

    my $v = Mail::DKIM2::Verifier->new(%key_source, AcceptAnyLocalPass => 1);
    $v->headers_only(1) if $headers_only;
    $v->skip_timestamp_check(1) if $args{SkipTimestampCheck};
    (my $text = $embedded->as_string) =~ s/\r?\n/\r\n/g;
    $v->PRINT($text);
    $v->CLOSE;

    # The DSN itself, from the bytes as they arrived: re-serializing the
    # Email::MIME we parsed could move a byte the body hash covers.
    my $dv = Mail::DKIM2::Verifier->new(%key_source);
    $dv->skip_timestamp_check(1) if $args{SkipTimestampCheck};
    (my $dsn_text = $raw) =~ s/\r?\n/\r\n/g;
    $dv->PRINT($dsn_text);
    $dv->CLOSE;
    my $dsn_result = $dv->result;

    my $dsn_sig = _origin_sig(parse_mime($dsn_text));
    my ($alignment, $alignment_detail) =
        ($dsn_result eq 'pass') ? _check_alignment($dsn_sig, $top)
      : ($dsn_result eq 'none') ? ('none', 'DSN carries no DKIM2-Signature of its own')
      :                           ('none', "DSN's own signature did not verify");

    # A DSN with no signature of its own (dsn_result none) is reported as
    # such, so a caller can relay it as the legacy bounce it is, but it is not
    # ok: anyone holding a copy of the returned message could have written
    # it, and point 1 has no d= to align.
    # Section 16.4 tests the returned message's header fields, and its body
    # only when present: a localpass (a Null Recipe upstream, whose body
    # section 16.3 removes) counts as a pass does.
    my $ok = (($v->result // '') =~ /\A(?:pass|localpass)\z/)
          && $dsn_result eq 'pass'
          && ($alignment ne 'fail');

    return {
        ok               => $ok ? 1 : 0,
        result           => $v->result,
        details          => $v->result_detail,
        top              => $top,
        dsn_result       => $dsn_result,
        dsn_details      => $dv->result_detail,
        dsn_sig          => $dsn_sig,
        alignment        => $alignment,
        alignment_detail => $alignment_detail,
        headers_only     => $headers_only ? 1 : 0,
        embedded         => $embedded,
    };
}

# Propagate a received DSN upstream (-12 §16.3).
#
# §16.4 is not optional here: "If the verification fails then the DSN MUST
# NOT be propagated any further", so propagate authenticates first and croaks
# rather than re-signing a DSN it could not authenticate as ours. That needs a
# PubkeyCallback; a caller that has authenticated already (or is exercising
# the rebuild machinery on a fixture, as t/dsn.t does) passes
# SkipAuthentication => 1 to say so.
sub propagate {
    my ($class, %args) = @_;
    Mail::DKIM2::Util::check_options("$class->propagate", \%args,
        qw(Message ForwarderDomain Signer PubkeyCallback Resolver
           SkipAuthentication SkipTimestampCheck));
    my $raw = $args{Message}              or croak "propagate: need Message";
    my $fwd = $args{ForwarderDomain} or croak "propagate: need ForwarderDomain";
    my $signer = $args{Signer}        or croak "propagate: need Signer";

    unless ($args{SkipAuthentication}) {
        my $auth = $class->authenticate(
            Message            => $raw,
            SkipTimestampCheck => $args{SkipTimestampCheck},
            map { exists $args{$_} ? ($_ => $args{$_}) : () }
                qw(PubkeyCallback Resolver),
        );
        unless ($auth->{ok}) {
            croak "propagate: DSN did not authenticate (§16.4), not propagating: "
                . (($auth->{result} // '') !~ /\A(?:pass|localpass)\z/
                     ? ($auth->{details} // $auth->{result} // 'unknown')
                     : $auth->{alignment_detail});
        }
    }

    my ($dsn, $orig_idx, $orig_part) = _parse_report($raw, 'propagate');
    my @parts = $dsn->subparts;

    my $headers_only = ($orig_part->content_type // '') =~ m{text/rfc822-headers}i;
    my $embedded = _embedded($orig_part);

    # 0. The hop to strip is ForwarderDomain's own: the returned original's
    #    top signature must be its. Authentication shows the chain is
    #    genuine, not that this caller added the top hop.
    my $own = _top_sig($embedded);
    my $own_d = $own ? ($own->domain // '') : '';
    croak "propagate: ForwarderDomain $fwd is not the d= ($own_d) of the "
        . "returned message's top DKIM2-Signature, so that hop is not ours to strip"
        unless lc $own_d eq lc $fwd;

    # 1. Undo the Forwarder's outward modification (reverses the highest MI and
    #    removes that Message-Instance header). If the body cannot be
    #    regenerated, fall back to headers-only.
    my $body_recoverable = 1;
    {
        # Determine whether the top MI declares an unrecoverable body.
        my @mis = $embedded->header_raw('Message-Instance');
        if (@mis) {
            my ($high) = sort { (extract_mi_version($b) // 0) <=> (extract_mi_version($a) // 0) } @mis;
            my $mi_obj = Mail::DKIM2::MessageInstance->parse($high);
            $body_recoverable = 0 if $mi_obj->unrecoverable;
        }
        my $undone = Mail::DKIM2::MessageInstance->undo($embedded);
        $embedded = $undone if $undone;   # undo() returns undef if no MI present
    }

    # 2. Remove the DKIM2-Signature the Forwarder added on the outward journey.
    _strip_top_sig($embedded);

    # 3. The propagated DSN is addressed to the MAIL FROM of the now-highest
    #    DKIM2-Signature of the rebuilt original.
    my $top = _top_sig($embedded);
    my $upstream = $top ? $top->mail_from : undef;
    croak "propagate: no remaining DKIM2-Signature to derive upstream MAIL FROM"
        unless defined $upstream;
    # -12 section 16: no DSN goes to a null MAIL FROM.
    croak "propagate: the now-top DKIM2-Signature mf= is <>, so no DSN may be sent"
        if $upstream =~ /\A<\s*>\z/;

    # 4. Rebuild the embedded part. If the body is unrecoverable, emit
    #    text/rfc822-headers (headers only); otherwise message/rfc822.
    my $rebuilt_original;
    if ($headers_only || !$body_recoverable) {
        # headers only — strip the body
        $rebuilt_original = _headers_only_part($embedded);
    } else {
        $rebuilt_original = Email::MIME->create(
            attributes => { content_type => 'message/rfc822', encoding => '7bit' },
            body => $embedded->as_string,
        );
    }

    # 5. Replace the original part; leave the human-readable and
    #    delivery-status parts in place (a fuller implementation would rewrite
    #    the human-readable text to remove destination-specific detail).
    $parts[$orig_idx] = $rebuilt_original;
    $dsn->parts_set(\@parts);

    # 6. The propagated DSN is a NEW message: one Message-Instance (v=1) and one
    #    DKIM2-Signature, signed by the Forwarder with MAIL FROM <>. So the
    #    inbound DSN's OWN instance and signature go: they belong to the DSN we
    #    received, which we have already authenticated (§16.4) and are not
    #    continuing. Leaving them makes the new instance m=2 on a chain whose
    #    i=1 is somebody else's, which is not a chain at all.
    $dsn->header_raw_set('Message-Instance');
    $dsn->header_raw_set('DKIM2-Signature');
    # 7. A new message from the Forwarder, so its From is the Forwarder's:
    #    -12 section 11 requires a From Authentic for the i=1 signature,
    #    and the reporting MTA's From would name the destination the
    #    message went to, which section 16.3 says to remove.
    $dsn->header_raw_set('From', "Mail Delivery System <postmaster\@$signer->{Domain}>");

    $signer->{MailFrom} = '<>';
    $signer->{RcptTo}   = [$upstream];
    return { raw => _sign_as_new($signer, $dsn), upstream_mailfrom => $upstream };
}

1;

__END__

=encoding utf8

=head1 NAME

Mail::DKIM2::DSN - DKIM2-signed Delivery Status Notifications

=head1 SYNOPSIS

    use Mail::DKIM2::DSN;

    # A DSN for a message we are bouncing, signed with MAIL FROM <>.
    my $out = Mail::DKIM2::DSN->generate(
        Message      => $inbound_bytes,
        Signer       => Mail::DKIM2::Signer->new(..., MailFrom => '<>'),
        ReportingMTA => 'mx.example.com',
        Status       => '5.7.1',
        Reason       => 'rejected by policy',
    );
    # $out->{raw}, $out->{send_to}

    # Is this DSN about a message we forwarded, and genuine?
    my $auth = Mail::DKIM2::DSN->authenticate(
        Message        => $dsn_bytes,
        PubkeyCallback => \&lookup,      # or omit to use DNS
    );
    # $auth->{ok}, $auth->{top} (our signature), $auth->{alignment}

    # Send it on towards the original sender.
    my $out = Mail::DKIM2::DSN->propagate(
        Message         => $dsn_bytes,
        ForwarderDomain => 'fwd.example',
        Signer          => $signer,       # MailFrom => '<>'
        PubkeyCallback  => \&lookup,
    );
    # $out->{raw}, $out->{upstream_mailfrom}

=head1 DESCRIPTION

-12 section 16 describes how a DSN (RFC 3464, structured per RFC 6522)
is signed, checked and passed back along the chain. A forwarder that
receives a DSN for a message it forwarded rebuilds the enclosed original
to the state it was in when it went out (undoing its own Message-Instance
and removing the signature and instance it added), then re-signs the whole
DSN as a new message with MAIL FROM C<< <> >>, so it carries exactly one
Message-Instance and one DKIM2-Signature.

This module implements draft-ietf-dkim-dkim2-spec-12; see L<Mail::DKIM2/STATUS>
for what that means for the wire format and the API, and
L<Mail::DKIM2/CONVENTIONS> for the option, input and error conventions every
module here follows.

=head1 CLASS METHODS

Each takes named arguments and returns a hashref. Each croaks on a
message that is not an RFC 6522 DSN or on a missing required argument.

=head2 generate(%args)

Builds a three-part C<multipart/report> DSN returning C<Message>, signed
by C<Signer> (which must have C<< MailFrom => '<>' >>), From
C<postmaster@> the signer's C<Domain> (-12 section 11). C<To> is the
envelope sender to bounce to; if omitted it is the top DKIM2-Signature's
C<mf=> (never the C<From:> header field, as before 0.23). C<ReportingMTA>,
C<Status> (default C<5.7.1>) and C<Reason> fill the delivery-status part.
Returns C<< { raw => $bytes, send_to => $address } >>.

Croaks, sending nothing, unless C<may_generate> allows it: never for a
message whose top C<mf=> is C<< <> >>, nor for one that is not
Provisionally Verified (-12 section 16), checked with C<PubkeyCallback> or
C<Resolver> (DNS when neither is given) and C<SkipTimestampCheck>, which
are new in 0.23.

=head2 may_generate(%args)

Whether a DSN may be sent for C<Message> at all: its top DKIM2-Signature's
C<mf=> is not C<< <> >>, and it is Provisionally Verified (see
L<Mail::DKIM2::Verifier/provisionally_verified()>), with keys from
C<PubkeyCallback> or C<Resolver> and C<SkipTimestampCheck> as above. Given
C<Domain>, the DSN's signing domain, also that it relaxed-matches a
recipient in the top C<rt=> (-12 sections 7.1 item 4 and 16.2):
C<generate> passes its Signer's. Returns C<(1, undef)>, or C<(0, $why)>.
New in 0.23; C<Domain> in 0.28.

=head2 authenticate(%args)

Checks C<Message>, a DSN, per -12 section 16.4: the returned original's
chain verifies (from its headers alone if that is all the DSN carries),
the DSN's own signature verifies, and the DSN's C<d=> is aligned with the
returned original's top C<rt=>. Keys come from C<PubkeyCallback> if given,
else from DNS through C<Resolver> (a L<Net::DNS::Resolver> is made if
neither is given); C<SkipTimestampCheck> is passed to the verifiers too.
Returns a hashref with C<ok>; C<top>, the returned original's highest
signature, for the caller to recognise as its own by C<d=> and C<mf=>;
C<result>, C<details>, C<dsn_result>, C<dsn_details>, C<dsn_sig>;
C<alignment> (C<pass>, C<fail> or C<none>) and C<alignment_detail>;
C<headers_only>; and C<embedded>, the returned original as an
L<Email::MIME>.

What C<ok> covers: the returned original's chain verified, the DSN's own
signature verified, and its C<d=> is not misaligned with the returned
original's C<rt=> (an C<nd=> top signature has no C<rt=> to align with). A DSN that carries no DKIM2-Signature of its own (C<dsn_result>
C<none>, as from an MTA that does not sign its bounces) is not C<ok>,
however genuine the returned original: anyone holding a copy of that
message could have written the report. It is reported as such so that a
caller can relay it unchanged, as the legacy bounce it is, rather than
re-sign it. C<ok> does not say the message was one I<this> host sent:
compare C<top>'s C<d=> and C<mf=> with your own.

=head2 propagate(%args)

Authenticates C<Message> as above (pass C<< SkipAuthentication => 1 >> if
the caller already has), then rebuilds and re-signs it as described. Croaks
rather than propagate a DSN that does not authenticate: -12 section 16.4
says such a DSN MUST NOT be propagated; C<PubkeyCallback> and C<Resolver>
are passed to C<authenticate>. C<ForwarderDomain> is the C<d=> of the hop
to strip, and must be the C<d=> of the returned original's top
DKIM2-Signature: propagate croaks rather than strip another domain's hop.
Croaks rather than propagate towards a null C<mf=> (C<< <> >>, -12 section
16). The propagated DSN is From C<postmaster@> the signer's C<Domain>.
Returns C<< { raw => $bytes, upstream_mailfrom => $address } >>.

=head1 AUTHOR

Bron Gondwana E<lt>brong@fastmailteam.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2025-2026 Fastmail Pty Ltd.  This is free software; you can
redistribute it and/or modify it under the same terms as Perl itself.

=cut
