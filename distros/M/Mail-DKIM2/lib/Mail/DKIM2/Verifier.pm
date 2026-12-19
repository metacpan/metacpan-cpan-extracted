package Mail::DKIM2::Verifier;
use strict;
use warnings;

our $VERSION = '0.38';

use base 'Mail::DKIM2::HeaderParser';
use MIME::Base64 qw(decode_base64);
use Carp;
use Time::HiRes ();
use Scalar::Util ();

use Mail::DKIM2::Key ();
use Mail::DKIM2::Util ();
use Mail::DKIM2::Common qw(MAX_SIGNATURE_ITEMS MAX_RECIPIENTS combine_sets FUTURE_LIMIT EXPIRY);
use Mail::DKIM2::Address qw(domain_of to_alabel relaxed_domain_match);
use Mail::DKIM2::Canon qw(build_signing_input check_ignore_prefixes);
use Mail::DKIM2::Signature;
use Mail::DKIM2::MessageInstance;
use Mail::DKIM2::BodyPlan;
use Mail::DKIM2::Chain;
use Mail::DKIM2::HeaderPlan;

# The key class of a signing algorithm this verifier implements (-11 §3.2,
# §3.3; Common::signature_algorithm), or undef: an s= item of any other
# algorithm is a PERMERROR member of its group (§14.6).
sub _key_class {
    my ($alg) = @_;
    my $entry = Mail::DKIM2::Key::signature_algorithm($alg) or return;
    return $entry->{key_class};
}

# How long a key lookup sent in the background at the end of the headers is
# waited for, from when it was sent, before it is asked again the ordinary
# way (query(), with the resolver's retries and other nameservers). The
# answer normally arrives while the body is hashed; one that has not come in
# a second is treated as lost, not waited out.
our $PREFETCH_WAIT = 1;

# How often a background lookup still in flight is polled while waiting.
our $PREFETCH_POLL = 0.005;

# The most keys asked for in the background per message, the top signature's
# first. The prefetch runs before any field is judged, so a message naming
# thousands of selectors must not open thousands of sockets; a key not
# prefetched is asked for with query() if it is ever needed.
our $PREFETCH_MAX = 8;

# The longest one message's DNS lookups (keys and Domain Policy Records)
# are waited for in all, in seconds. A message may name hundreds of keys
# under nameservers that never answer, each of them worth the resolver's
# whole timeout; once this much time has gone on waiting, the lookups not
# yet made fail at once, as a DNS failure does (TEMPERROR).
our $LOOKUP_BUDGET = 20;

sub _now { Time::HiRes::time() }


sub known_options {
    return qw(SkipTimestampCheck AllowUnsignedMI MidProcess HeadersOnly
              PubkeyCallback PolicyCallback Resolver IgnorePrefixes NextDomainOK
              InstancesOnly MailFrom RcptTo AcceptedAt AcceptLocalPass
              AcceptAnyLocalPass);
}

sub init {
    my $self = shift;
    $self->SUPER::init;
    # The chain's fields by number: m => raw field, i => { raw, sig }.
    $self->{_chain}       = Mail::DKIM2::Chain->new;
    $self->{_mi_headers}  = $self->{_chain}->instance_fields;
    $self->{_dk2_headers} = $self->{_chain}->signature_entries;
    $self->{result}              = undef;
    $self->{details}             = undef;
    $self->{diagnostic}          = undef;
    $self->{_null_m}             = undef;
    $self->{_null_refused}       = undef;
    # Options the constructor was given stay; the rest get their defaults.
    $self->{$_} //= 0 for qw(SkipTimestampCheck MidProcess AllowUnsignedMI HeadersOnly
                             InstancesOnly);
    check_ignore_prefixes($self->{IgnorePrefixes});
    croak "AcceptLocalPass must be an arrayref of domains"
        if defined $self->{AcceptLocalPass} && ref $self->{AcceptLocalPass} ne 'ARRAY';
    croak "RcptTo must be an arrayref of addresses"
        if defined $self->{RcptTo} && ref $self->{RcptTo} ne 'ARRAY';
    croak "AcceptedAt must be a time in seconds since the epoch"
        if defined $self->{AcceptedAt} && $self->{AcceptedAt} !~ /\A[0-9]+\z/;
}

# An envelope address as -11 section 14.4 compares it: angle brackets on,
# the local-part exactly as written, the domain without regard to case.
sub _envelope_key {
    my ($addr) = @_;
    (my $a = $addr // '') =~ s/\A\s+//;
    $a =~ s/\s+\z//;
    $a =~ s/\A<(.*)>\z/$1/s;
    my $at = rindex($a, '@');
    $a = substr($a, 0, $at) . lc substr($a, $at) if $at >= 0;
    return "<$a>";
}

# -11 section 14.4, first paragraph: MAIL FROM exactly equal to the top
# signature's mf=, every RCPT TO present in its rt=. Only with the envelope
# (MailFrom, RcptTo) -- which only the caller has -- and only for the true top.
sub _verify_envelope {
    my ($self, $sig, $i) = @_;
    if (defined $self->{MailFrom}) {
        my $want = _envelope_key($self->{MailFrom});
        my $mf = $sig->mail_from;
        return $self->_error(fail => "DKIM2-Signature i=$i MAIL FROM $want did not match")
            unless defined $mf && _envelope_key($mf) eq $want;
    }
    if ($self->{RcptTo}) {
        my %rt = map { _envelope_key($_) => 1 } @{ $sig->rcpt_to || [] };
        for my $r (@{ $self->{RcptTo} }) {
            my $want = _envelope_key($r);
            return $self->_error(fail => "DKIM2-Signature i=$i RCPT TO $want did not match")
                unless $rt{$want};
        }
    }
    return 1;
}

sub skip_timestamp_check {
    my ($self, $val) = @_;
    $self->{SkipTimestampCheck} = $val if defined $val;
    return $self->{SkipTimestampCheck};
}

# allow_unsigned_mi: permit a Message-Instance whose m= is higher than any
# DKIM2-Signature's m=, which -11 §14 otherwise makes a PERMERROR (see
# finish_body).
#
# Set this on an OUTBOUND path. A Signer legitimately holds the new
# Message-Instance before the signature covering it exists, so a verify run
# over that in-progress state must not reject it. Do NOT set it when
# verifying mail that arrived from elsewhere: there the unsigned instance is
# exactly the accountability gap the spec is closing.
#
# mid_process implies it, because a partial chain view always looks like this:
# Validate.pm strips higher-numbered DKIM2-Signature headers for its top-down
# walk while keeping every Message-Instance.
sub allow_unsigned_mi {
    my ($self, $val) = @_;
    $self->{AllowUnsignedMI} = $val if defined $val;
    return $self->{AllowUnsignedMI};
}

# next_domain_ok: an OUTBOUND signer's own d=. A top DKIM2-Signature carrying
# nd= is then acceptable when nd= names that domain (case-insensitively): the
# caller is the hop the imaginary hop pointed at, and its signature is the one
# nd= promised. Any other nd= on top is refused. Unset (the default) keeps the
# inbound rule: a top nd= is a permerror.
sub next_domain_ok {
    my ($self, $val) = @_;
    $self->{NextDomainOK} = $val if defined $val;
    return $self->{NextDomainOK};
}

# mid_process: set when this Verifier is being run against a partial view of
# the chain (e.g. Validate.pm's per-level sub-verify, which strips
# higher-numbered DKIM2-Signature headers before re-verifying). In that view
# the highest remaining i= is NOT the true top of the whole chain, so the
# top-nd= rejection below (only valid for a final, whole-message verify)
# must be suppressed. Defaults to 0: a standalone/whole-message verify still
# rejects a true top nd=.
sub mid_process {
    my ($self, $val) = @_;
    $self->{MidProcess} = $val if defined $val;
    return $self->{MidProcess};
}

# headers_only: the message being verified has no body, as with the returned
# original in a DSN's text/rfc822-headers part (-11 §16.4). Signatures
# and the chain are checked as usual; of the Message-Instance content check,
# only the header hash of the top instance can be, so only that is.
sub headers_only {
    my ($self, $val) = @_;
    $self->{HeadersOnly} = $val if defined $val;
    return $self->{HeadersOnly};
}

# instances_only: check the Message-Instance chain and stop there, for a
# caller that has had the signatures verified already (Gate's VerifyResult).
# The result is 'pass' when the chain is intact. The signatures are not
# checked, so an instance none of them covers is no fault here either.
sub instances_only {
    my ($self, $val) = @_;
    $self->{InstancesOnly} = $val if defined $val;
    return $self->{InstancesOnly};
}

sub handle_header {
    my ($self, $field_name, $contents, $line) = @_;
    $self->{_chain}->add_field($field_name, $contents, $line);
}

# The message's Message-Instance and DKIM2-Signature fields, numbered
# (Mail::DKIM2::Chain). Complete once the header block has been read.
sub chain { return $_[0]->{_chain} }

# Verification happens in finish_body, unless the header fields alone already
# decide the result.
sub finish_header {
    my $self = shift;
    if (my $error = $self->_structure_error) {
        $self->{result}  = 'permerror';
        $self->{details} = $error;
        $self->stop;
        return;
    }

    # With no DKIM2 field at all the verdict is 'none' already, so the body
    # is not kept: most mail carries no DKIM2, and a verifier run on every
    # message would otherwise hold a copy of each. Instances with no
    # signature (AllowUnsignedMI, MidProcess, InstancesOnly: anything else
    # has stopped above) still have their chain walked.
    unless (%{$self->{_dk2_headers}} || %{$self->{_mi_headers}}) {
        # -11 section 14.2 (contract E1): the fifth output state.
        $self->{result}  = 'none';
        $self->{details} = 'NONE: No DKIM2 header fields found';
        $self->finish_body;
        $self->stop;
        return;
    }

    $self->_prefetch_keys
        if %{$self->{_dk2_headers}} && !$self->{InstancesOnly};

    $self->_start_plans;
    $self->_prefetch_policies
        if %{$self->{_dk2_headers}} && !$self->{InstancesOnly};
}

# -11 section 14.2, structure: what the fields' names and m=/i= numbers
# alone decide (Mail::DKIM2::Chain::structure_error, in the interop
# contract's fixed order). undef if the chain's shape is sound.
#
# InstancesOnly: the signatures are the caller's, so only the instances. An
# instance above every signature's m= is one nothing vouches for -- but not
# for an outbound signer (AllowUnsignedMI: it holds the instance it is about
# to sign) or a partial chain view (MidProcess).
#
# Before any of that: a header section holding a line that is not a field
# (HeaderParser::malformed_header). No instance hashed that line, so no
# result about the message can stand. A message with no DKIM2 field is
# still 'none': there is no DKIM2 result to give. Then a field over
# MAX_FIELD_LENGTH octets (HeaderParser::long_header), on the same terms.
sub _structure_error {
    my ($self) = @_;
    if (%{$self->{_dk2_headers}} || %{$self->{_mi_headers}}) {
        return 'PERMERROR: malformed header field' if $self->malformed_header;
        return 'PERMERROR: header field too long'  if $self->long_header;
    }
    return $self->{_chain}->structure_error(
        Signatures    => $self->{InstancesOnly} ? 0 : 1,
        AllowUnsigned => ($self->{AllowUnsignedMI} || $self->{MidProcess}) ? 1 : 0);
}

# From the header fields, work out every instance's header hash
# (HeaderPlan) and plan its body (BodyPlan), then hash the body as it
# arrives: the body is never kept, and no earlier version of the message is
# rebuilt. The instances are parsed once, highest m= first, stopping at one
# that does not parse; the chain walk reports that one in verify()'s words.
# HeadersOnly: there is no body to plan, and what arrives is discarded.
sub _start_plans {
    my ($self) = @_;
    my $hplan  = Mail::DKIM2::HeaderPlan->new($self->{headers},
        IgnorePrefixes => $self->{IgnorePrefixes});
    my (@parsed, %parsed, %parse_error);
    for my $v (reverse $self->{_chain}->instance_numbers) {
        my ($obj, $error) = $self->{_chain}->instance($v);
        unless ($obj) {
            $parse_error{$v} = $error;
            last;
        }
        push @parsed, $obj;
        $parsed{$v} = $obj;
    }
    $self->{_planned} = { parsed => \%parsed, parse_error => \%parse_error };
    $self->{_header_plan} = $hplan->plan(@parsed);
    if ($self->{HeadersOnly}) {
        $self->{_body_sink} = sub { };
        return;
    }
    my $plan = $self->{_body_plan} = Mail::DKIM2::BodyPlan->new(@parsed);
    $self->{_body_sink} = sub { $plan->add($_[0]) };
}

sub finish_body {
    my $self = shift;

    my %mi_map  = %{$self->{_mi_headers}};
    my %dk2_map = %{$self->{_dk2_headers}};

    # -11 section 14.2, structure (also checked at the end of the headers,
    # which stops there on a fault).
    if (my $error = $self->_structure_error) {
        return $self->_outcome($error);
    }

    # The Message-Instances first, then the signatures over them: a
    # signature is worth checking, and its key worth fetching, only over
    # instances that describe the message.
    #
    # Section 14.2, content: every Message-Instance on its own, by ascending
    # m= -- its tag list, then a duplicate hash algorithm, then its Recipe,
    # copy-range order included (MessageInstance->parse checks in that
    # order). Only the bound a message gives a range is left for the chain
    # walk.
    #
    for my $v (sort { $a <=> $b } keys %mi_map) {
        my ($obj, $error) = $self->{_chain}->instance($v);
        return $self->_outcome($error) unless $obj;
    }
    # -11 sections 13.1, 14.1 and 14.2: a Null Recipe under a signature
    # makes a message that otherwise verifies Correctly Transported, not
    # Fully Verified. That is localpass when local policy accepts every
    # domain that set one, and a PERMERROR naming the lowest instance it
    # does not accept otherwise. An instance no signature covers yet is the
    # signer's own (AllowUnsignedMI, MidProcess) and is not counted.
    my @nulls = $self->{_chain}->null_recipe_signers;
    my ($refused) = $self->{AcceptAnyLocalPass} ? ()
        : $self->{_chain}->unaccepted_null_recipes($self->{AcceptLocalPass});
    $self->{_null_m} = @nulls ? $nulls[0]{m} : undef;
    $self->{_null_refused} = $refused;
    my @verified = @nulls
        ? ('localpass', "Message-Instance m=$nulls[0]{m} has a null recipe") : ('pass');
    my $null_error = $refused && "Message-Instance m=$refused->{m} has a null recipe";

    # Section 14.7: walk the chain, top down, so the highest instance that
    # fails is the one reported. Under eval: a string died with anywhere in
    # it is a permerror result, never an exception out of CLOSE.
    my $mi_chain_ok = eval { $self->_verify_mi_chain };
    if (my $err = $@) {
        die $err if ref $err;
        chomp $err;
        return $self->_outcome($err);
    }
    return unless $mi_chain_ok;

    if ($self->{InstancesOnly}) {
        my $top = (sort { $b <=> $a } keys %mi_map)[0];
        return $self->_error(permerror => $null_error) if $top && $null_error;
        @{$self}{qw(result details)} = $top
            ? ($verified[0], $verified[1] // "Message-Instance m=1..$top intact")
            : ('none', 'no Message-Instance headers found');
        return;
    }
    unless (keys %dk2_map) {
        $self->{result} = 'none';
        $self->{details} = keys %mi_map ? 'no DKIM2-Signature headers found'
                                        : 'NONE: No DKIM2 header fields found';
        return;
    }

    my $max_i = (sort { $b <=> $a } keys %dk2_map)[0];
    my $signature = $dk2_map{$max_i}{sig};

    # Contract C9: the signatures are checked in -11 section 14 order,
    # each section over every signature from i=1 up, so the first error
    # found is the primary one. Section 14.2: each field on its own.
    for my $i (1..$max_i) {
        return unless $self->_check_sig_field($i);
    }

    # Section 14.3: the timestamps.
    for my $i (1..$max_i) {
        return unless $self->_check_sig_time($i);
    }

    # Section 14.4: the top signature's nd=, then the Chain of Custody
    # (each signature against the one below it, and its own mf= against
    # its d=).
    #
    # -11 sections 13.2 and 14.4: a message whose highest-numbered
    # DKIM2-Signature carries nd= needs an out-of-band arrangement to be
    # accepted, and this verifier has none: the signer that writes nd=
    # normally writes the signature it promises too.
    #
    # Only valid for a FINAL, whole-message verification: $max_i here is the
    # top of whatever chain view this Verifier was fed. During a partial/
    # mid-chain verify (mid_process set, e.g. by Validate.pm's per-level
    # sub-verify after stripping higher signatures) that "top" is not the
    # real top of the chain, so this rejection must be suppressed.
    #
    # An outbound signer (next_domain_ok set to its own d=) may extend a chain
    # whose top nd= names it: that is the bridge it was named to complete.
    if (!$self->{MidProcess}
        && defined $signature->next_domain && length $signature->next_domain) {
        my $ok = $self->{NextDomainOK};
        if (defined $ok && length $ok) {
            if (lc $signature->next_domain ne lc $ok) {
                return $self->_error(permerror => "not signing: top signature nd="
                    . $signature->next_domain . " names another domain");
            }
            # nd= names us: carry on
        } else {
            return $self->_error(fail => "DKIM2-Signature i=$max_i unexpected nd= tag");
        }
    }
    # A top nd= that got this far is an outbound signer's own bridge: the
    # envelope belongs to the signature it is about to add, not this one.
    return unless $self->{MidProcess}
        || (defined $signature->next_domain && length $signature->next_domain)
        || $self->_verify_envelope($signature, $max_i);
    return unless $self->_verify_chain();

    # Sections 14.5 and 14.6 together, signature by signature: the s=
    # groups combine each item's key and signature results (D3).
    for my $i (1..$max_i) {
        return unless $self->_check_sig_items($i);
    }

    # -11 section 11, 14.8: every From the message has had must be
    # Authentic for the signature that answers for it.
    return unless $self->_verify_from;

    return $self->_error(permerror => $null_error) if $null_error;
    $self->{result} = $verified[0];
    $self->{details} = $verified[1] // "i=1..$max_i verified";
}

# From must be Authentic (-11 sections 11 and 14.8): the From in effect
# when each signature was made (see the pairs below), each version of the
# header read from the header plan. An instance
# no signature covers (AllowUnsignedMI, MidProcess) has no signature to
# answer for its From: the signer gate leaves that to the Signer, which
# checks the From it is about to sign.
sub _verify_from {
    my ($self) = @_;
    my %dk2_map = %{$self->{_dk2_headers}};
    for my $pair ($self->_from_pairs) {
        my ($i, $from) = @$pair;
        my $d = $dk2_map{$i}{sig}->domain // '';
        return 0 unless $self->_from_pair_authentic($i, $d, @$from);
    }

    # -11 sections 11.2 and 14.8: an instance above m=1 with a Body Recipe
    # that is not null changes From as well, to one Authentic for the hop
    # that added it -- the lowest i= whose m= reaches the instance. A From it
    # kept must already be Authentic for that hop.
    my $hplan = $self->{_header_plan};
    my $prev_m = 0;
    for my $i (sort { $a <=> $b } keys %dk2_map) {
        my $sig = $dk2_map{$i}{sig};
        my $m = 0 + ($sig->version // 0);
        for my $k ($self->{_chain}->body_changes_keeping_from($prev_m, $m)) {
            my $e = Mail::DKIM2::Address::from_pair_error($sig->domain // '', sub {
                my ($dom) = @_;
                return $self->{_policy}{$dom} //= $self->_domain_policy($dom);
            }, @{ ($hplan && $hplan->values_at($k, 'From')) // [] }) or next;
            return $self->_error(temperror => "DKIM2-Signature i=$i $e->[1]")
                if $e->[0] eq 'temperror';
            return $self->_error(permerror => "Message-Instance m=$k From header field is unchanged");
        }
        $prev_m = $m if $m > $prev_m;
    }
    return 1;
}

# The (i, From values) pairs section 14.8 checks, as [$i, \@from] in i
# order: worked out from the header fields alone (the From at each state
# comes from the Recipes), so the policy prefetch can use them too.
sub _from_pairs {
    my ($self) = @_;
    my %dk2_map = %{$self->{_dk2_headers}};
    my @sigs = map { [$_, 0 + ($dk2_map{$_}{sig}->version // 0)] } sort { $a <=> $b } keys %dk2_map;
    return unless @sigs;

    my $hplan = $self->{_header_plan} or return;

    # -11 §11, the -07 contract C5 as corrected by Ruling 19: the From in effect when
    # each signature was made. i=1 against the From at state m(i=1); each
    # i >= 2 against the From at state m(i) when an instance k with
    # m(i-1) < k <= m(i) replaced From. A From replaced before any signature
    # covered it (an unsigned ingress m=1 a list rewrote in m=2 before
    # signing i=1) is never checked.
    my @pairs;
    my $prev_m;
    for my $sig (@sigs) {
        my ($i, $m) = @$sig;
        my $due = $i == 1
            || (defined $prev_m && $self->{_chain}->instances_changing('From', $prev_m, $m));
        $prev_m = $m;
        push @pairs, [$i, $hplan->values_at($m, 'From') // []] if $due;
    }
    return @pairs;
}

# -11 section 14.8 for one signature and the From it is checked against
# (contract E3.1): 1, or 0 with the outcome recorded. The From domain
# relaxed-matches d= (d= is it or above it), or else d= is below the From
# domain and that domain's Domain Policy Record does not forbid it.
sub _from_pair_authentic {
    my ($self, $i, $d, @from) = @_;
    my $e = Mail::DKIM2::Address::from_pair_error($d, sub {
        my ($dom) = @_;
        return $self->{_policy}{$dom} //= $self->_domain_policy($dom);
    }, @from) or return 1;
    return $self->_error($e->[0] => "DKIM2-Signature i=$i $e->[1]");
}

# The Domain Policy Record for $dom (an A-label, lowercased): 'open',
# 'strict', 'multiple' (Common::domain_policy) or 'temperror'. From the
# PolicyCallback when there is one, else a TXT query of _domainkey.$dom
# through the Resolver, as the key fetch makes it: only when d= is below the
# From domain, reading the answer _prefetch_policies asked for if any.
sub _domain_policy {
    my ($self, $dom) = @_;
    # Without a PolicyCallback, fetch_domain_policy: it reads the answer
    # _prefetch_policies asked for, if any, before it queries.
    my ($p, $why) = Mail::DKIM2::Key::policy_from_source($dom,
        $self->{PolicyCallback} // sub { $self->fetch_domain_policy($_[0]) },
        sub { $self->_resolver }, $self);
    $self->{diagnostic} = $why if defined $why;
    return $p;
}

# fetch_domain_policy($domain): the default Domain Policy Record source, the
# TXT records at _domainkey.$domain (each RR's strings joined) as an
# arrayref; [] for NXDOMAIN or no TXT. Dies with "TEMPERROR: ..." when the
# lookup fails otherwise. A PolicyCallback may call it for domains it does
# not handle itself.
sub fetch_domain_policy {
    my ($self, $dom) = @_;
    my $fqdn = "_domainkey.$dom";
    # The prefetched answer when there is one (_prefetch_policies), else
    # query(): the key fetch's path.
    my ($reply, $err) = @{ $self->_key_reply($fqdn) };
    unless ($reply) {
        $err //= '';
        return [] if $err =~ /^(?:NXDOMAIN|NOERROR|NODATA)\s*$/i;
        croak "TEMPERROR: DNS lookup for $fqdn failed: $err";
    }
    return [ map { join '', $_->txtdata } grep { $_->type eq 'TXT' } $reply->answer ];
}

# Every instance against the version of the message it describes, top down
# to m=1: each hash, and each Recipe's verdict, is the plans' -- nothing is
# rebuilt. Past an instance with a null body Recipe (the body before it is
# gone) only the header history is checked. HeadersOnly: only the top
# instance's header hash can be checked, so only that is.
sub _verify_mi_chain {
    my ($self) = @_;
    my ($plan, $hplan) = @{$self}{qw(_body_plan _header_plan)};
    $plan->finish if $plan;
    my $p = $self->{_planned};
    my @nums = reverse $self->{_chain}->instance_numbers;
    return 1 unless @nums;

    my $headers_only = $self->{HeadersOnly};
    for my $num (@nums) {
        my $mi = $p->{parsed}{$num};
        my ($ok, $err) = $mi
            ? $mi->_check_hashes($num,
                  sub { $hplan->header_hash($num, $_[0]) // '' },
                  $headers_only ? undef : sub { $plan->body_hash($num, $_[0]) // '' })
            : (0, $p->{parse_error}{$num});
        return $self->_mi_mismatch($num, $err) unless $ok;

        last if $num <= 1 || $self->{HeadersOnly};

        $headers_only = 1 if $mi->unrecoverable;
        if (my $e = $plan->recipe_error($num) // $hplan->recipe_error($num)) {
            return $self->_mi_undo_failed($num, $e);
        }
    }
    return 1;
}

# Instance $num does not match the content it describes.
sub _mi_mismatch {
    my ($self, $num, $err) = @_;
    # MessageInstance's reasons carry their state and -11 section 14.2 /
    # 14.7 words: a malformed instance is a PERMERROR, a hash that does
    # not match ("FAIL: Message-Instance m=N header hash sha256 mismatch")
    # a FAIL.
    return $self->_outcome($err // "FAIL: Message-Instance m=$num header hash mismatch");
}

# Instance $num's Recipe does not undo: a copy range past the end of what
# it copies (parse has refused a bad step already, D6) is "contains invalid
# JSON". Which range is kept for diagnostic().
sub _mi_undo_failed {
    my ($self, $num, $err) = @_;
    if (defined $err) {
        (my $why = "$err") =~ s/\s+\z//;
        # Already a verdict (the instances do not form a chain, say).
        return $self->_outcome($why) if $why =~ /\A(?:PERMERROR|FAIL|TEMPERROR): /;
        $self->{diagnostic} = $why;
    }
    return $self->_error(permerror => "Message-Instance m=$num contains invalid JSON");
}

# Signature $i's checks, one -11 section 14 step at a time (contract C9:
# finish_body runs each step over every signature before the next). Each
# returns 1, or 0 with the outcome recorded.

# Section 14.2: the field on its own -- its tags, mf=/rt= form, the
# section 10.9 duplicate and limit rules, and every implemented item's
# value. Keeps the items to check and the signing input for the later steps.
sub _check_sig_field {
    my ($self, $i) = @_;

    my %mi_map  = %{$self->{_mi_headers}};
    my %dk2_map = %{$self->{_dk2_headers}};
    my $dk2_entry = $dk2_map{$i};
    my $signature = $dk2_entry->{sig};

    # -11 section 8: a tag given twice makes the whole list
    # invalid; and a field that does not parse is a syntax error -- never
    # verified with its malformed parts dropped (follow-up review F3, F4).
    return $self->_error(permerror => "DKIM2-Signature i=$i syntax error")
        if $signature->duplicate_tag || $signature->syntax_error;

    # Only include headers that existed when signature $i was created:
    # - DKIM2-Sig headers with i <= $i
    # - MI headers with m <= the version referenced by signature $i
    # (A signature with no m= covers none, and is "tag=m missing" below.)
    my $max_v = $signature->version || 0;

    my $signing_input = build_signing_input(
        instances  => [ map { $mi_map{$_} } sort { $a <=> $b } grep { $_ <= $max_v } keys %mi_map ],
        signatures => [ map { $dk2_map{$_}{raw} } sort { $a <=> $b } grep { $_ < $i } keys %dk2_map ],
        signing    => $dk2_entry->{raw},
    );

    # -11 section 10: every DKIM2-Signature MUST carry i=, m=, t=, d=, s=. Checked
    # via get_tag() (not the sequence/version/timestamp/domain accessors)
    # because those accessors just proxy get_tag() and would themselves
    # return undef for an absent tag anyway -- get_tag() is used directly
    # here to make explicit that "missing" means "tag truly absent", not
    # coerced to 0/''. (Verified against TagValueList::get_tag/Signature.pm:
    # none of these accessors coerce a missing tag to a false-but-defined
    # value.)
    for my $t (qw(i m t d s)) {
        my $present =
              $t eq 's' ? ($signature->sig_count ? 1 : 0)
            : $t eq 'd' ? (defined($signature->get_tag('d')) && length $signature->get_tag('d'))
            :             defined $signature->get_tag($t);
        return $self->_error(permerror => "DKIM2-Signature i=$i tag=$t missing")
            unless $present;
    }


    # -11 section 10: a signature carries either nd= or both mf= and rt=,
    # never both forms. nd= together with mf= or rt= makes the mf= (or rt=)
    # the unexpected tag.
    my $nd_tag = $signature->get_tag('nd');
    my $mf_tag = $signature->get_tag('mf');
    my $rt_tag = $signature->get_tag('rt');
    if (defined $nd_tag) {
        return $self->_error(permerror => "DKIM2-Signature i=$i tag=mf was unexpected")
            if defined $mf_tag;
        return $self->_error(permerror => "DKIM2-Signature i=$i tag=rt was unexpected")
            if defined $rt_tag;
    } else {
        return $self->_error(permerror => "DKIM2-Signature i=$i tag=mf missing")
            unless defined $mf_tag;
        return $self->_error(permerror => "DKIM2-Signature i=$i tag=rt missing")
            unless defined $rt_tag;
    }

    # -11 section 14.2 (contract E6): i=1 MUST NOT carry the exploded flag.
    # A well-formedness check, before the item checks and any key fetch.
    return $self->_error(permerror => "DKIM2-Signature i=1 has an exploded flag")
        if $i == 1 && grep { $_ eq 'exploded' } @{ $signature->flags || [] };

    # Local check: n= nonce must not exceed 64 characters (no -08 string).
    my $nonce = $signature->get_tag('n');
    return $self->_error(permerror => "n= nonce exceeds 64 characters at i=$i")
        if defined $nonce && length($nonce) > 64;

    # t= is 1*DIGIT. A malformed value is a syntax error even when the
    # age check is skipped; it used to numify to 0 and skip that check.
    my $ts = $signature->timestamp;
    return $self->_error(permerror => "DKIM2-Signature i=$i syntax error")
        unless defined $ts && $ts =~ /\A[0-9]+\z/;

    # -11 sections 10.5, 10.6: mf= and each rt= MUST be a bracketed RFC 5321
    # path; one that is not is malformed.
    my $mf_raw = $signature->mail_from;
    return $self->_error(permerror => "DKIM2-Signature i=$i syntax error")
        if defined $mf_raw && length $mf_raw && $mf_raw !~ /^<.*>$/s;
    my $rcpts = $signature->rcpt_to || [];
    for my $r (@$rcpts) {
        return $self->_error(permerror => "DKIM2-Signature i=$i syntax error")
            unless defined $r && $r =~ /^<.*>$/s;
    }

    # Every item's value must be a padded base64string (section 2.14),
    # whether or not this verifier implements its algorithm: the grammar is
    # the same for all. An unknown algorithm is a PERMERROR member of its
    # group (-11 section 14.6, _check_sig_items), never verified. Names
    # match exactly: they are case-sensitive (section 2.14), and a name
    # that is merely like a known one must never be verified as it.
    for my $idx (0 .. $signature->sig_count - 1) {
        return $self->_error(permerror => "DKIM2-Signature i=$i syntax error")
            unless Mail::DKIM2::Util::is_base64string($signature->signature_value($idx) // '');
    }
    # Local policy (MAX_RECIPIENTS): after every syntax error, the tag
    # checks and the exploded flag; before the duplicate Selector, the item
    # limit and any key fetch -- the same place in every implementation.
    return $self->_error(permerror => "DKIM2-Signature i=$i has more than "
        . MAX_RECIPIENTS . " recipients")
        if @$rcpts > MAX_RECIPIENTS;
    # -11 section 10.9: a duplicate Selector within this signature's s=
    # tag, in any group -- after the values' syntax, before the item limit
    # (contract D2/D3), and before any DNS lookup or crypto work.
    if (my @dup_errors = $signature->check_duplicates) {
        return $self->_outcome($dup_errors[0]);
    }
    # Local policy (MAX_SIGNATURE_ITEMS): before any key is fetched.
    return $self->_error(permerror => "DKIM2-Signature i=$i has more than "
        . MAX_SIGNATURE_ITEMS . " signatures")
        if $signature->sig_count > MAX_SIGNATURE_ITEMS;
    $dk2_entry->{signing_input} = $signing_input;
    return 1;
}

# Section 14.3: a signature made more than 14 days before delivery, or more
# than a day after it, is not Fully Verified: a FAIL under -08 (D5).
# "Delivery" is when the message was accepted over SMTP: AcceptedAt for a
# caller verifying later than that, else now.
sub _check_sig_time {
    my ($self, $i) = @_;
    return 1 if $self->{SkipTimestampCheck};
    my $ts  = $self->{_dk2_headers}{$i}{sig}->timestamp;
    my $now = $self->{AcceptedAt} // time();
    return $self->_error(fail => "DKIM2-Signature i=$i signature is from the future")
        if $ts > $now + FUTURE_LIMIT;
    return $self->_error(fail => "DKIM2-Signature i=$i signature expired")
        if $now > $ts + EXPIRY;
    return 1;
}

# Sections 14.5 and 14.6 for signature $i: each s= item's key, then its
# signature, as one result per item -- -11 section 14.6 combines them by the
# s= groups, and an item's key error counts only if no group passes, so the
# two cannot be separate passes over every signature (the -08 contract, D3).
# An item is a PERMERROR if this verifier does not implement its algorithm
# (no key is fetched for it); a TEMPERROR if its key cannot be fetched; a
# PERMERROR if its key record is absent or unusable (section 14.5's
# strings); else PASS or FAIL by its signature.
sub _check_sig_items {
    my ($self, $i) = @_;
    my $dk2_entry = $self->{_dk2_headers}{$i};
    my $signature = $dk2_entry->{sig};
    my @results = map { [ map { [ $self->_check_sig_item($i, $_) ] } @$_ ] }
                  @{ $signature->sig_groups };
    my ($state, $why) = combine_sets(\@results,
        "FAIL: DKIM2-Signature i=$i no group of signatures passed");
    return 1 if $state eq 'pass';
    return $self->_outcome($why);
}

# One s= item's [$state, $text] (see _check_sig_items).
sub _check_sig_item {
    my ($self, $i, $idx) = @_;
    my $dk2_entry = $self->{_dk2_headers}{$i};
    my $signature = $dk2_entry->{sig};
    my $sel = $signature->selector($idx) // '?';
    my $alg = $signature->algorithm($idx) // '';
    return ('permerror', "PERMERROR: DKIM2-Signature i=$i selector $sel algorithm unknown")
        unless _key_class($alg);

    # The fetch is eval'd whichever way the key is sourced: a pubkey
    # callback may end in fetch_public_key(), which dies on transient DNS.
    # Guarding only the no-callback branch once let that croak escape the
    # verifier and take the caller down with it -- the reflector dropped the
    # message outright instead of reflecting it unsigned.
    my $pubkey;
    my $fetched = eval {
        $pubkey = $self->{PubkeyCallback}
            ? $self->{PubkeyCallback}->($signature, $idx, $self)
            : $self->fetch_public_key($signature, $idx);
        1;
    };
    unless ($fetched) {
        die $@ if ref $@;
        # Drop croak's " at FILE line N." tail: this reason may be
        # reported in Authentication-Results on mail we send out, and our
        # source paths are nobody else's business.
        (my $why = $@) =~ s/\s+at\s+\S+\s+line\s+\d+\.?\s*\z//;
        $why =~ s/\s+\z//;
        # A key record that is there but unusable (section 14.5: several
        # records, a syntax error, revoked, the wrong key type).
        return ('permerror', "PERMERROR: DKIM2-Signature i=$i public key $sel $1")
            if $why =~ /\APERMERROR:\s*(.*)\z/s;
        # A transient DNS failure is a TEMPERROR -- retryable, not a
        # permanent "does not exist", and emphatically not a FAIL, which
        # reads as a forged signature. The resolver's reason goes to
        # diagnostic(), not into the section 14.5 string.
        $self->{diagnostic} = $why;
        return ('temperror', "TEMPERROR: DKIM2-Signature i=$i public key $sel could not be fetched");
    }
    # Section 14.5: "a DNS result that indicates the key is absent is
    # considered to be a PERMERROR".
    return ('permerror', "PERMERROR: DKIM2-Signature i=$i public key $sel does not exist")
        unless $pubkey;

    # The key must be of the signature's algorithm. A PubkeyCallback
    # hands back any key object, so check what it is.
    return ('permerror', "PERMERROR: DKIM2-Signature i=$i public key $sel algorithm mismatch")
        unless Mail::DKIM2::Key::key_fits_algorithm($alg, $pubkey);

    # -11 sections 3.2 and 14.6: an RSA key under 1024 bits is too short
    # (contract E5). A PubkeyCallback's key has not been through
    # parse_dkim_key_record, which refuses one, so it is checked here too.
    return ('permerror', "PERMERROR: DKIM2-Signature i=$i public key $sel too short")
        if $alg eq 'rsa-sha256' && $pubkey->size * 8 < 1024;

    my $signing_input = $dk2_entry->{signing_input};
    my $sig_raw = decode_base64($signature->signature_value($idx));
    my $verified = eval {
        Mail::DKIM2::Key::signature_algorithm($alg)->{verify}->($pubkey, $signing_input, $sig_raw);
    };
    if ($@) {
        die $@ if ref $@;
        ($self->{diagnostic} = "$@") =~ s/\s+\z//;
        $verified = 0;
    }
    return $verified ? ('pass')
         : ('fail', "FAIL: DKIM2-Signature i=$i selector $sel incorrect signature");
}

# Chain of Custody (-11 section 7.1 item 1, section 14.4). Every failure is
# a FAIL (-08 moved them from PERMERROR: contract D5). For each signature S, from i=1 up:
#
# - S against the one below it, P (from i=2): if P carries nd=, S's d= must
#   be that domain (without regard to case), and nothing else is compared.
#   Otherwise some rt= address of P must relaxed-match (section 7.2) --
#   when S has nd= or a null mf=, S's d= (the rt= domain shortened);
#   otherwise S's mf= domain (shortened) against the rt= domain.
# - S's own mf= domain must relaxed-match its d=, unless the mf= is null or
#   S has nd= (and so no mf=).
#
# Which of the two tests runs first only matters for which error is
# reported when both fail; the link to P comes first.
sub _verify_chain {
    my ($self) = @_;
    my %dk2_map = %{$self->{_dk2_headers}};
    my @dk2_is = sort { $a <=> $b } keys %dk2_map;

    my $has_nd = sub { my $nd = $_[0]->next_domain; defined $nd && length $nd };
    for my $idx (0 .. $#dk2_is) {
        my $i   = $dk2_is[$idx];
        my $sig = $dk2_map{$i}{sig};
        my $d   = $sig->domain // '';
        my $mf  = $sig->mail_from;
        my $null_mf = defined $mf && $mf =~ /\A<\s*>\z/;

        if ($idx > 0) {
            my $p_i  = $dk2_is[$idx - 1];
            my $prev = $dk2_map{$p_i}{sig};
            if ($has_nd->($prev)) {
                return $self->_error(fail => "DKIM2-Signature i=$p_i nd= does not match")
                    unless (to_alabel($prev->next_domain) =~ tr/A-Z/a-z/r) eq (to_alabel($d) =~ tr/A-Z/a-z/r);
            } else {
                my @rt = map { [domain_of($_)] } @{ $prev->rcpt_to || [] };
                if ($has_nd->($sig) || $null_mf) {
                    return $self->_error(fail =>
                        "DKIM2-Signature i=$i d= does not match the rt= of i=$p_i")
                        unless grep { $_->[0] && !$_->[1] && relaxed_domain_match($_->[0], $d) } @rt;
                } else {
                    my ($mfd, $lit) = domain_of($mf);
                    return $self->_error(fail =>
                        "DKIM2-Signature i=$i mf= does not match the rt= of i=$p_i")
                        unless $mfd && !$lit
                            && grep { $_->[0] && !$_->[1] && relaxed_domain_match($mfd, $_->[0]) } @rt;
                }
            }
        }

        if (defined $mf && !$null_mf && !$has_nd->($sig)) {
            my ($mfd, $lit) = domain_of($mf);
            return $self->_error(fail => "DKIM2-Signature i=$i mf= and d= do not match")
                unless $mfd && !$lit && relaxed_domain_match($mfd, $d);
        }
    }

    return 1;
}

# Record an outcome: result $state, details "STATE: $text" (-11 section
# 14.1's form). Returns 0, for "return $self->_error(...)".
sub _error {
    my ($self, $state, $text) = @_;
    $self->{result}  = $state;
    $self->{details} = uc($state) . ": $text";
    return 0;
}

# Record a reason that may already carry its state ("FAIL: ...", as
# MessageInstance reports a hash mismatch): that state, else PERMERROR.
# Returns 0.
sub _outcome {
    my ($self, $reason) = @_;
    $reason //= 'unknown error';
    if ($reason =~ /\A(PERMERROR|FAIL|TEMPERROR): (.*)\z/s) {
        return $self->_error(lc $1 => $2);
    }
    return $self->_error(permerror => $reason);
}

# --- Public key lookup ---

# fetch_public_key($signature, $idx): the default key source, a TXT lookup of
# <selector>._domainkey.<d=> through the Resolver option (a Net::DNS::Resolver
# or anything with the same query/errorstring interface; one is made if none
# was given). Returns a Crypt::PK object, or undef when the answer positively
# says there is no such record. Anything else -- a timeout, SERVFAIL, REFUSED,
# a network error, or an errorstring this code has never seen -- dies with a
# TEMPERROR: -11 §13 makes a DNS failure retryable, never a permanent "no
# verifiable signature items", and emphatically never a 'fail', which reads as
# a forged signature. _check_sig_item's eval maps the die to temperror.
# A record that is there but unusable dies with "PERMERROR: <why>" instead
# (-11 §14.5): more than one TXT record, a record that does not validate
# (parse_dkim_key_record), revoked, or a key type that is not the signature
# algorithm's -- mapped to permerror, with the selector.
#
# A PubkeyCallback replaces this; it is called as ($signature, $idx, $verifier)
# so a callback that only overrides some keys can fall back to
# $verifier->fetch_public_key($signature, $idx) and keep the classification.
sub fetch_public_key {
    my ($self, $signature, $idx) = @_;
    $idx //= 0;
    my $sel = $signature->selector($idx);
    my $dom = $signature->domain;
    croak "missing selector or domain" unless $sel && $dom;

    my $fqdn = "$sel._domainkey.$dom";
    my ($reply, $err) = @{ $self->{_key_replies}{lc $fqdn} //= $self->_key_reply($fqdn) };
    unless ($reply) {
        $err //= '';
        return if $err =~ /^(?:NXDOMAIN|NOERROR|NODATA)\s*$/i;
        croak "TEMPERROR: DNS lookup for $fqdn failed: $err";
    }
    # One TXT RR may hold several strings, joined with nothing between;
    # several RRs for one selector are an error (-11 §14.5).
    # -11 section 3.8: records beginning v= other than DKIM1 are ignored
    # before counting (contract E4).
    my @txt = Mail::DKIM2::Key::key_records(
        map { join '', $_->txtdata } grep { $_->type eq 'TXT' } $reply->answer);
    return unless @txt;
    croak "PERMERROR: has multiple records\n" if @txt > 1;
    my ($key, $why) = Mail::DKIM2::Key::parse_dkim_key_record($txt[0]);
    $why = 'algorithm mismatch'
        if $why && $why eq 'has an unsupported key type';
    croak "PERMERROR: $why\n" if $why;
    # §10.9: the key's type must be the signature's algorithm's.
    my $alg = $signature->algorithm($idx) // '';
    croak "PERMERROR: algorithm mismatch\n"
        if _key_class($alg) && !Mail::DKIM2::Key::key_fits_algorithm($alg, $key);
    return $key;
}

sub _resolver {
    my ($self) = @_;
    return $self->{Resolver} //= do {
        require Net::DNS::Resolver;
        Net::DNS::Resolver->new;
    };
}

# Whether $resolver's background calls can be used for the prefetch. A
# subclass of Net::DNS::Resolver that overrides send or query (its own
# transport, caching, metrics -- FastMTA's and authentication_milter's do)
# but not bgsend would have Net::DNS's bgsend bypass it, and that asks only
# the first nameserver; such a resolver gets every lookup through query().
# One that provides its own bgsend is trusted with it.
sub _can_prefetch {
    my ($resolver) = @_;
    return 0 unless Scalar::Util::blessed($resolver);
    my $bgsend = $resolver->can('bgsend') or return 0;
    require Net::DNS::Resolver;
    return 1 if $bgsend != (Net::DNS::Resolver->can('bgsend') // 0);
    for my $method (qw(send query)) {
        my $own = $resolver->can($method) // 0;
        return 0 unless $own == (Net::DNS::Resolver->can($method) // -1);
    }
    return 1;
}

# Every key the signatures name, asked for at once, in the background, as
# soon as the header fields are in: the answers come back while the body
# arrives and is hashed. Only with a resolver whose background calls are
# safe to use (_can_prefetch), and not when a PubkeyCallback fetches the
# keys. Never fatal: a key not asked for here is asked for when it is wanted.
sub _prefetch_keys {
    my ($self) = @_;
    return if $self->{PubkeyCallback};
    my $resolver = $self->_resolver;
    return unless _can_prefetch($resolver);
    my $sent = 0;
    for my $entry (sort { $b->{sig}->sequence <=> $a->{sig}->sequence }
                   values %{$self->{_dk2_headers}}) {
        last if $sent >= $PREFETCH_MAX;
        my $sig = $entry->{sig};
        eval {
            my $dom = $sig->domain or return;
            for my $idx (0 .. ($sig->sig_count || 0) - 1) {
                return if $sent >= $PREFETCH_MAX;
                next unless _key_class($sig->algorithm($idx) // '');
                my $sel = $sig->selector($idx) or next;
                my $fqdn = "$sel._domainkey.$dom";
                next if $self->{_key_queries}{lc $fqdn};
                $sent++;
                my $handle = $resolver->bgsend($fqdn, 'TXT') or next;
                $self->{_key_queries}{lc $fqdn} =
                    [$handle, Time::HiRes::time() + $PREFETCH_WAIT];
            }
        };
        die $@ if ref $@;
    }
}

# The Domain Policy Records section 14.8 may need, asked for in the
# background at the end of the headers with the keys (0.30): for each
# (signature, From) pair whose d= is below the From domain -- the only case
# that looks one up -- _domainkey.<From domain>, at most $PREFETCH_MAX
# domains. Under the same conditions as the key prefetch (_can_prefetch),
# and not with a PolicyCallback. Never fatal: a record not asked for here
# is asked for with query() when it is wanted.
sub _prefetch_policies {
    my ($self) = @_;
    return if $self->{PolicyCallback};
    my $resolver = $self->_resolver;
    return unless _can_prefetch($resolver);
    my %dk2_map = %{$self->{_dk2_headers}};
    my $sent = 0;
    my @pairs = eval { $self->_from_pairs };
    die $@ if ref $@;
    for my $pair (@pairs) {
        last if $sent >= $PREFETCH_MAX;
        my ($i, $from) = @$pair;
        my $d = $dk2_map{$i}{sig}->domain // next;
        my ($state, $dom) = Mail::DKIM2::Address::from_mailbox(@$from);
        next unless $state eq 'ok' && length $d
            && !relaxed_domain_match($dom, $d) && relaxed_domain_match($d, $dom);
        my $fqdn = "_domainkey.$dom";
        next if $self->{_key_queries}{lc $fqdn};
        $sent++;
        my $handle = eval { $resolver->bgsend($fqdn, 'TXT') };
        die $@ if ref $@;
        next unless $handle;
        $self->{_key_queries}{lc $fqdn} = [$handle, Time::HiRes::time() + $PREFETCH_WAIT];
    }
}

# The DNS answer for $fqdn as [$reply] or [undef, $error], query()'s
# results: from the background query if it gave one that settles it (an
# answer, NXDOMAIN, or NOERROR with none), else from query().
sub _key_reply {
    my ($self, $fqdn) = @_;
    if (($self->{_lookup_waited} // 0) >= $LOOKUP_BUDGET) {
        delete $self->{_key_queries};       # nothing more is read from these
        return [undef, "this message's lookups have taken $LOOKUP_BUDGET s"];
    }
    my $started = _now();
    my $answer = $self->_key_reply_unbudgeted($fqdn);
    $self->{_lookup_waited} += _now() - $started;
    return $answer;
}

sub _key_reply_unbudgeted {
    my ($self, $fqdn) = @_;
    my $resolver = $self->_resolver;
    if (my $q = delete $self->{_key_queries}{lc $fqdn}) {
        my $ready = 1;
        while ($resolver->bgbusy($q->[0])) {    # may swap in a TCP handle
            my $left = $q->[1] - Time::HiRes::time();
            if ($left <= 0) { $ready = 0; last }
            # Sleep between polls: a resolver's bgbusy need not block.
            my $poll = $PREFETCH_POLL > 0.001 ? $PREFETCH_POLL : 0.001;
            Time::HiRes::sleep($left < $poll ? $left : $poll);
        }
        # A truncated answer (Net::DNS's TCP retry failed) settles nothing.
        my $packet = $ready && $resolver->bgread($q->[0]);
        if ($packet && !$packet->header->tc) {
            my $rcode = $packet->header->rcode;
            return [$packet] if $packet->header->ancount;
            return [undef, $rcode] if $rcode eq 'NXDOMAIN' || $rcode eq 'NOERROR';
        }
    }
    my $reply = $resolver->query($fqdn, 'TXT');
    return [$reply, $reply ? undef : $resolver->errorstring];
}

sub resolver {
    my ($self, $val) = @_;
    $self->{Resolver} = $val if defined $val;
    return $self->{Resolver};
}

sub set_pubkey_callback {
    my ($self, $cb) = @_;
    $self->{PubkeyCallback} = $cb;
}

sub set_policy_callback {
    my ($self, $cb) = @_;
    $self->{PolicyCallback} = $cb;
}

sub result {
    my $self = shift;
    return $self->{result} || 'none';
}

sub result_detail {
    my $self = shift;
    my $result = $self->result;
    if ($self->{details}) {
        return "$result ($self->{details})";
    }
    return $result;
}

# The DKIM2-Signature fields the message carried, parsed, in ascending i=
# order. Valid once the header block has been read. A host building an
# Authentication-Results field takes header.d and header.i from the top one.
sub signatures    { return $_[0]->{_chain}->signatures }
sub top_signature { return $_[0]->{_chain}->top_signature }

# The bare reason for the result, with no result word wrapped around it.
# result_detail() is the display form ("temperror (...)"); callers that embed
# the reason in a report of their own -- an Authentication-Results comment, say
# -- want this one, or they end up saying the result twice.
sub details {
    my $self = shift;
    return $self->{details};
}

# -11 section 13 (contract D9): a pass for which every instance's hashes
# were checked -- not one below a null body Recipe, whose instances' body
# hashes cannot be, nor a HeadersOnly or InstancesOnly verification.
# failure_sequence(): after CLOSE, the i= of the DKIM2-Signature a result
# other than pass, localpass or none is attributed to -- header.i in
# Authentication-Results (draft-gondwana-dkim2-authres-03 section 4.2) -- or
# undef. The details name a signature, or an instance: then it is the
# lowest i= signature whose m= is that instance's.
sub failure_sequence {
    my ($self) = @_;
    return if ($self->{result} // 'none') =~ /\A(?:pass|localpass|none)\z/;
    my $details = $self->{details} // return;
    my $chain = $self->{_chain};
    if ($details =~ /\bDKIM2-Signature i=([0-9]+)\b/) {
        return $chain->signature($1) ? 0 + $1 : undef;
    }
    my ($m) = $details =~ /\bMessage-Instance m=([0-9]+)\b/ or return;
    for my $sig ($chain->signatures) {
        return 0 + $sig->sequence if ($sig->version // 0) == $m;
    }
    return;
}

# null_recipe_instance(): after CLOSE, the m= of the lowest Message-Instance
# with a Null Recipe that a signature covers, or undef. Set whatever the
# result: a localpass has one, and so may a fail.
sub null_recipe_instance { return $_[0]->{_null_m} }

# null_recipe_refused(): after CLOSE, { m, domain } for the lowest Null
# Recipe under a signature that AcceptLocalPass does not accept, or undef.
# Set whatever the result.
sub null_recipe_refused { return $_[0]->{_null_refused} }

sub fully_verified {
    my ($self) = @_;
    return ($self->{result} // '') eq 'pass'
        && !$self->{HeadersOnly} && !$self->{InstancesOnly} ? 1 : 0;
}

# provisionally_verified(): -11 section 13.2. After CLOSE, true when the
# highest i= DKIM2-Signature and the highest m= Message-Instance pass that
# section's checks -- the initial assessment that lets a receiver accept a
# message, and the only kind of message a DSN may be sent for (section
# 16.2). A pass is; otherwise the top signature and the top instance are
# checked on their own, whatever went wrong lower down: the signature
# covers the top instance (step 1), its s= passes (2), the instance's h=
# passes (3), the envelope matches its mf= and rt= when the Verifier was
# given one (4: MailFrom, RcptTo), and its d= relaxed-matches its mf=
# unless that is null (5).
# A top signature with nd= is not (section 13.2's last paragraph). The
# verdict (result, details, diagnostic) is left as it was.
sub provisionally_verified {
    my ($self) = @_;
    return $self->{_provisional} //= $self->_provisionally_verified ? 1 : 0;
}

sub _provisionally_verified {
    my ($self) = @_;
    # An InstancesOnly pass has checked no signature (review of 0.28).
    return 0 if $self->{InstancesOnly};
    return 1 if ($self->{result} // '') =~ /\A(?:pass|localpass)\z/;
    return 0 if $self->{_stopped} && !$self->{result};
    my %dk2 = %{ $self->{_dk2_headers} || {} };
    my %mi  = %{ $self->{_mi_headers}  || {} };
    my ($max_i) = sort { $b <=> $a } keys %dk2;
    my ($top_m) = sort { $b <=> $a } keys %mi;
    return 0 unless $max_i && $top_m;
    my $sig = $dk2{$max_i}{sig};
    my $nd  = $sig->next_domain;
    return 0 if defined $nd && length $nd;
    return 0 unless ($sig->version // '') =~ /\A[0-9]+\z/ && $sig->version == $top_m;

    local @{$self}{qw(result details diagnostic)};
    # -11 section 13.2 steps 2 and 5: the top signature's s= passes, and its
    # d= relaxed-matches its mf= unless that is null. Timestamps are not a
    # step: a message too old to be Fully Verified may still be reported on.
    my $sig_ok = eval {
        $self->_check_sig_field($max_i) && $self->_check_sig_items($max_i);
    };
    die $@ if ref $@;
    return 0 unless $sig_ok;
    # Step 4, for a caller that gave the envelope.
    return 0 unless $self->_verify_envelope($sig, $max_i);
    my $mf = $sig->mail_from;
    if (defined $mf && $mf !~ /\A<\s*>\z/) {
        my ($mfd, $lit) = domain_of($mf);
        return 0 unless $mfd && !$lit && relaxed_domain_match($mfd, $sig->domain // '');
    }

    my $obj = $self->{_chain}->instance($top_m) or return 0;

    # The plans' hashes: none were made if the header fields alone decided
    # the result.
    my $hplan = $self->{_header_plan} or return 0;
    my $header_cb = sub { $hplan->header_hash($top_m, $_[0]) // '' };
    my $body_cb;
    if (my $plan = $self->{_body_plan}) {
        $plan->finish;
        $body_cb = sub { $plan->body_hash($top_m, $_[0]) // '' };
    }
    my ($ok) = $obj->_check_hashes($top_m, $header_cb, $body_cb);
    return $ok ? 1 : 0;
}

# More about the reason, for a log, where there is more: the resolver's
# error behind a key that could not be fetched, the copy range behind a
# Recipe that does not undo. Never part of the -08 string in details().
sub diagnostic {
    my $self = shift;
    return $self->{diagnostic};
}

1;

__END__

=encoding utf8

=head1 NAME

Mail::DKIM2::Verifier - Verify the DKIM2-Signature chain on a message

=head1 SYNOPSIS

    use Mail::DKIM2::Verifier;

    my $verifier = Mail::DKIM2::Verifier->new->load($message);
    print $verifier->result, "\n";          # pass, localpass, fail, none, permerror, temperror
    print $verifier->result_detail, "\n";   # pass (i=1..3 verified)

    # Streaming, with CRLF line endings:
    my $v = Mail::DKIM2::Verifier->new(Resolver => $net_dns_resolver);
    $v->PRINT($chunk) for @chunks;
    $v->CLOSE;

    # For Authentication-Results:
    if (my $top = $v->top_signature) {
        printf "dkim2=%s header.d=%s header.i=%d\n",
            $v->result, $top->domain, $top->sequence;
    }

=head1 DESCRIPTION

Verifies every DKIM2-Signature on a message, not only the outermost: the
chain must be complete (C<i=1> to C<i=N> with no gaps), each signature must
verify over the headers that existed when it was made, consecutive hops must
satisfy the chain-of-custody rules of -11 section 14.4, and the
Message-Instance chain must undo cleanly back to the first instance, each
one matching the content it describes. Past a null body Recipe (the previous
body is gone) only the header history is checked. The outcome is a result and
a reason, never an exception; see C<result> below.

Extends L<Mail::DKIM2::HeaderParser>, which provides C<PRINT>, C<CLOSE>,
C<load> and the tie interface. The Message-Instances are checked first and
the signatures over them second, so no key is needed to refuse a message
whose instances do not describe it. A message with no DKIM2 field at all is
decided from its headers alone and its body is not kept.

This module implements draft-ietf-dkim-dkim2-spec-11; see L<Mail::DKIM2/STATUS>
for what that means for the wire format and the API, and
L<Mail::DKIM2/CONVENTIONS> for the option, input and error conventions every
module here follows.

=head1 CONSTRUCTOR

=head2 new(%options)

All options are optional. The boolean ones and C<Resolver> also have a
snake_case method of the same name that gets or sets them after
construction; C<PubkeyCallback> has C<set_pubkey_callback>.

=over 4

=item Resolver

A L<Net::DNS::Resolver> (or anything with the same C<query> and
C<errorstring> methods) for the default public-key lookup. Created on
demand if not given. A milter host passes its own so its timeouts apply.

If it also has Net::DNS's C<bgsend>, C<bgbusy> and C<bgread>, every key
the signatures name is asked for at once, in the background, as soon as
the header fields are in, and the answers are read when the signatures
are checked: the lookups overlap each other, the body's arrival and the
hashing. An answer that settles nothing -- none within
C<$Mail::DKIM2::Verifier::PREFETCH_WAIT> seconds (1) of being sent, or
SERVFAIL, or truncated -- is asked again with C<query>, so the verdicts
are those of one C<query> at a time. At most
C<$Mail::DKIM2::Verifier::PREFETCH_MAX> keys (8) are prefetched per
message, the top signature's first; any other key is asked for with
C<query> when it is needed. Not with a C<PubkeyCallback>.

One message's lookups, keys and Domain Policy Records together, are waited
for no longer than C<$Mail::DKIM2::Verifier::LOOKUP_BUDGET> seconds (20)
in all (new in 0.33). A message can name hundreds of keys under
nameservers that never answer; once that long has gone on waiting, the
lookups not yet made fail at once as a DNS failure does, and the result is
C<temperror>. Callbacks are not timed.

The Domain Policy Records the From check will need (a C<d=> below the From
domain it is checked against, worked out from the header fields and
Recipes) are prefetched the same way, at most C<PREFETCH_MAX> domains, and
not with a C<PolicyCallback> (new in 0.30).

A subclass of L<Net::DNS::Resolver> that overrides C<send> (its own
transport, caching or metrics) but not C<bgsend> gets no prefetch:
Net::DNS's C<bgsend> would bypass that C<send>, and asks only the first
nameserver. Every key is then asked for with C<query>, and so through the
subclass's C<send>. A resolver that provides its own C<bgsend> is used for
the prefetch.

=item PolicyCallback

A code reference that replaces the Domain Policy Record lookup (-11 section
3.9; new in 0.29). Called as C<< ($domain, $verifier) >>, with the From
domain as a lowercased A-label, only when a signature's C<d=> is below the
From domain (the "upwards" relaxed match of section 7.1 item 4), once per
domain per message. Returns an arrayref of the TXT strings at
C<< _domainkey.<domain> >> (each RR's strings joined), an empty arrayref or
undef for none, or dies with a C<TEMPERROR:> string for a transient failure.
The library does the rest: records not beginning C<v=DKIM1> are ignored,
more than one left is C<permerror>, and one that does not parse counts as
C<f=strict>. Without it the lookup goes through C<Resolver>, as the key
fetch does; see C<fetch_domain_policy>.

=item PubkeyCallback

A code reference that replaces the DNS lookup. Called as
C<< ($signature, $index, $verifier) >> for each item of each signature's
C<s=> tag; returns a L<Crypt::PK::RSA>, L<Crypt::PK::Ed25519> or L<Crypt::PK::ECC>
object, undef for "no such key", or dies with a string to report a transient
failure. It can fall back to C<< $verifier->fetch_public_key($signature,
$index) >> for keys it does not know.

=item SkipTimestampCheck

Do not fail a signature for the age of its C<t=>. For test fixtures.

=item IgnorePrefixes

An arrayref of header-field-name prefixes an operator's own border adds
and strips, excluded from the header hash. Anything but undef or an
arrayref croaks. See L<Mail::DKIM2/Operator-local header fields>.

=item AcceptLocalPass

An arrayref of the domains whose Null Recipes this receiver accepts (draft
-11 section 13.1). A message that verifies and has a Null Recipe under a
signature is C<localpass> when every domain that set one is listed, and
C<permerror> otherwise. The domain that set a Null Recipe is the C<d=> of
the lowest C<i=> signature covering its instance; it must match exactly.
New in 0.38.

=item AcceptAnyLocalPass

True to accept a Null Recipe from every domain: a tool that reports on a
message, with no policy of its own. New in 0.38.

=item AllowUnsignedMI

Permit a Message-Instance with a higher C<m=> than any signature covers,
which -11 section 14.2 otherwise makes a permerror ("is not signed"). For an outbound path
that verifies the message it is about to sign, where the new instance
legitimately exists before its signature does. Never set it on inbound
mail.

=item AcceptedAt

When the message was accepted over SMTP, in seconds since the epoch, for a
caller that verifies later than that: the C<t=> of every signature is
checked against it rather than against now (-11 section 14.3). New in 0.31.

=item MailFrom

=item RcptTo

The SMTP envelope the message arrived with: C<MailFrom> the MAIL FROM
address, C<RcptTo> an arrayref of the RCPT TO addresses (angle brackets
optional on either). Given, the top signature must match it (-11 section
14.4): MAIL FROM exactly equal to C<mf=>, and every RCPT TO present in
C<rt=>, local-parts compared exactly and domains without regard to case;
otherwise the result is C<fail>, "DKIM2-Signature i=N MAIL FROM <x> did not
match" or "... RCPT TO <x> did not match". A receiving MTA passes both:
without them nothing binds the message to the transaction it arrived in,
and a message signed for one recipient verifies when replayed to another.
Not checked under C<MidProcess>, or for a top signature carrying C<nd=>
(an outbound signer's bridge). New in 0.31.

=item NextDomainOK

An outbound signer's own C<d=>. A top signature carrying C<nd=> is then
accepted when C<nd=> equals it (case-insensitive), and refused with
"PERMERROR: not signing: top signature nd=X names another domain"
otherwise. Unset, a
top C<nd=> is the usual permerror.

=item MidProcess

The verifier is looking at a partial view of the chain, with higher
signatures stripped (as the validator does walking the chain top-down), so
the highest remaining signature is not the true top and the checks that
apply only to the top are suppressed. Implies C<AllowUnsignedMI>.

=item InstancesOnly

Check the shape of the chain and the Message-Instances, and stop: for a
caller that has had the signatures verified already. No key is fetched, an
instance no signature covers is allowed, and the result is C<pass>
(details C<"Message-Instance m=1..N intact">) when the instances match the
message, C<none> when there are none.

=item HeadersOnly

The message has no body, as with the returned original in a DSN's
C<text/rfc822-headers> part (-11 section 16.4). Signatures and the
chain are checked as usual; of the Message-Instance content check, only
the top instance's header hash can be, so only that is.

=back

An option not listed here croaks.

=head1 METHODS

=head2 PRINT($bytes), CLOSE(), load($input)

Feed the message; see L<Mail::DKIM2::HeaderParser>.

=head2 result()

One of the six -11 section 14.1 states, in lower case:

=over 4

=item C<pass>

A Fully Verified DKIM2 Message: every signature verified, the chain is
complete and consistent, the Message-Instance chain undoes cleanly, and
every From is Authentic.

=item C<localpass>

A Correctly Transported DKIM2 Message that is not Fully Verified: all of
the above holds, but an instance a signature covers has a Null Recipe, so
the body before that change cannot be rebuilt and the body hashes below it
were not checked, and local policy accepts that: C<AcceptLocalPass> lists
every domain that set one (section 13.1). With a domain that is not listed
the result is C<permerror>, C<"PERMERROR: Message-Instance m=E<lt>xE<gt> has
a null recipe"> (section 14.2), as it was from 0.29 to 0.37 for every Null
Recipe. New in 0.38. Code that tests for C<pass> treats it as not a pass.

=item C<fail>

Verification was completed and the message is not a Correctly Transported
DKIM2 Message (-11 section 14.1): a signature did not verify, a Message-Instance
does not match the content it describes, the Chain of Custody is broken, a
timestamp is too old or too far ahead, or a From is not Authentic.

=item C<none>

No DKIM2-Signature header fields. With no Message-Instance either; or,
under C<AllowUnsignedMI> or C<MidProcess>, with Message-Instances that
match the message (one that does not is the C<fail> or C<permerror> the
walk found). Otherwise a Message-Instance with no signature is "is not
signed", a C<permerror>.

=item C<permerror>

The message is malformed, or cannot be verified, in a way no retry will
fix: a missing or malformed field or tag, a gap in the chain, an unusable,
absent or malformed key, an algorithm this verifier does not implement, a
Recipe that is not valid JSON or does not undo, and the local limits (too
many fields, a repeated number).

=item C<temperror>

A public key could not be fetched for a transient reason. Retry later.

=back

Before C<CLOSE> this is C<none>.

=head2 details()

The reason, with no result word wrapped around it; undef when there is
none. For any result but C<pass> and C<none> it is the -08 human-readable
string, state included, e.g. C<"PERMERROR: DKIM2-Signature i=2 d= does not
match the rt= of i=1"> or C<"FAIL: Message-Instance m=1 body hash sha256
mismatch"> (sections 14.2 to 14.8). A check -08 has no string for keeps
its own words, with the C<PERMERROR: > prefix. For C<pass> it is
C<"i=1..N verified">, for C<localpass> C<"Message-Instance m=E<lt>xE<gt> has
a null recipe">, and for C<none> C<"no DKIM2-Signature headers
found">. Use this when embedding the reason in something that already
states the result, such as an Authentication-Results comment.

=head2 diagnostic()

More about the reason, for a log, when there is more; undef otherwise:
the resolver's error behind C<TEMPERROR: ... could not be fetched>, the
copy range behind a Recipe that does not undo. Never part of C<details>.
New in 0.23 (0.22 appended the resolver's error to the key-fetch reason).

=head2 fully_verified()

After C<CLOSE>: true when the message is a Fully Verified DKIM2 Message
(draft -11 section 13): the result is C<pass>, and the verification was not
C<HeadersOnly> or C<InstancesOnly>. A C<localpass> is not. New in 0.28.

=head2 null_recipe_instance()

After C<CLOSE>: the C<m=> of the lowest Message-Instance with a Null Recipe
that a DKIM2-Signature covers, or undef when there is none. A C<localpass>
always has one. New in 0.38.

=head2 null_recipe_refused()

After C<CLOSE>: C<< { m => $m, domain => $d } >> for the lowest
Message-Instance with a Null Recipe set by a domain C<AcceptLocalPass> does
not list, or undef. C<$d> is the domain to list to accept it
(L<Mail::DKIM2::Chain/null_recipe_signers()>). New in 0.38.

=head2 provisionally_verified()

After C<CLOSE>: true when the message is Provisionally Verified (-08
section 13.2) -- the highest C<i=> DKIM2-Signature covers the highest C<m=>
Message-Instance, its signatures pass, the instance's hashes match the
message, and its C<d=> relaxed-matches its C<mf=> (unless that is null) --
whatever else went wrong, timestamps included. The SMTP envelope is matched
against C<mf=> and C<rt=> when the Verifier was given one (C<MailFrom>,
C<RcptTo>; since 0.31), and is otherwise left to the caller. A receiver may
accept such a message and decide later; a DSN may only be sent for one
(section 16.2, L<Mail::DKIM2::DSN>). A C<pass> or C<localpass> is always
Provisionally Verified; a top signature with C<nd=> never is. Leaves C<result>,
C<details> and C<diagnostic> as they were. New in 0.23; the -08 checks in
0.28.

=head2 result_detail()

C<result> and C<details> together, e.g. C<"pass (i=1..3 verified)">.

=head2 signatures()

The DKIM2-Signature headers the message carried, as
L<Mail::DKIM2::Signature> objects in ascending C<i=> order.

=head2 chain()

The message's L<Mail::DKIM2::Chain>: its Message-Instance and
DKIM2-Signature fields by number, complete once the header block has been
read. New in 0.31.

=head2 top_signature()

The highest-C<i=> signature, or undef.

=head2 failure_sequence()

After C<CLOSE>: the C<i=> of the DKIM2-Signature the result is attributed
to, for C<header.i> in Authentication-Results
(draft-gondwana-dkim2-authres-03 section 4.2), or undef: for C<pass>,
C<localpass> and C<none>, and for a failure that belongs to no one
signature. A failure reported against a Message-Instance is attributed to
the lowest C<i=> signature whose C<m=> names it. C<header.d> is the C<d=> of
the C<i=1> signature, C<< $verifier->chain->signature(1) >>. New in 0.38.

=head2 fetch_public_key($signature, $index)

The default key source: a TXT lookup of
C<< <selector>._domainkey.<d=> >> through the C<Resolver> (the answer to
the background lookup sent at the end of the headers, if there was one; see
C<Resolver>). Each name is looked up once per message. Returns a key
object, undef when the answer positively says there is no such record
(NXDOMAIN, NOERROR or NODATA), and dies with a C<TEMPERROR:> message for
anything else, including a resolver error string it has never seen. The
verifier maps that die to C<temperror>: -11 section 13 makes a DNS
failure retryable, never a C<fail>, which would read as a forged
signature.

A record that is present but unusable dies with C<PERMERROR: E<lt>whyE<gt>>,
which the verifier reports as C<permerror> naming the selector (-08
section 14.5): C<has multiple records> (more than one TXT RR; several
strings in one RR are joined), C<has a syntax error> and C<has been
revoked> (see L<Mail::DKIM2::Key/parse_dkim_key_record>), or
C<algorithm mismatch> (a C<k=> that is not the signature algorithm's).
Records that begin with a C<v=> tag whose value is not C<DKIM1> are ignored
before they are counted (-11 section 3.8; new in 0.29).

=head2 fetch_domain_policy($domain)

The default source of the Domain Policy Record (-11 section 3.9, new in
0.29): the TXT records at C<< _domainkey.<domain> >>, each RR's strings
joined, as an arrayref: the answer to the background lookup sent at the
end of the headers, if there was one, else through the C<Resolver> with
C<query> (so a resolver that overrides only C<send> is used). An empty arrayref for NXDOMAIN,
NOERROR or NODATA; dies with C<TEMPERROR:> for anything else. A
C<PolicyCallback> may call it for domains it does not answer itself.

=head2 resolver([$resolver]), set_pubkey_callback(\&cb), set_policy_callback(\&cb), skip_timestamp_check([$bool]), allow_unsigned_mi([$bool]), next_domain_ok([$domain]), mid_process([$bool]), headers_only([$bool]), instances_only([$bool])

Get or set the constructor options of the same names.

=head1 VERIFICATION PROCESS

=over 4

=item 1.

B<Shape.> At most 32 Message-Instance and 32 DKIM2-Signature fields, every
DKIM2-Signature parses with an C<i=> that is a positive integer (one that
does not is never skipped: "PERMERROR: DKIM2-Signature has a missing or
malformed i= tag"), every C<i=> and C<m=> a chain number (1*DIGIT, at
most two digits naming 1 to 99, and no more than 32; C<01> is 1), no
C<i=> or C<m=> twice, and no Message-Instance above
the highest signed C<m=>. Any of these is a C<permerror> decided from the headers alone,
before any key is fetched. A tag repeated within one signature, in any
case, is a syntax error found when that signature is checked.

=item 2.

B<Chain completeness.> C<i=1> to C<i=N> with no gaps; likewise C<m=1> to
the highest instance, or the highest a signature covers.

=item 3.

B<Content.> Each Message-Instance's tags and Recipe, by ascending C<m=>.
Then the top Message-Instance must match the message; its Recipe is applied
and the next instance down checked against the result, back to C<m=1>;
past an instance with a null body Recipe the walk continues over the
header history only. All of this comes before any signature is looked at,
so a message whose instances do not describe it is refused without a key
being fetched, and a hash that does not match is the error reported
whatever is wrong with the signatures.

=item 4.

B<Each signature.> Its tags (C<i=>, C<m=>, C<t=>, C<d=>, C<s=>, and either
C<nd=> or both C<mf=> and C<rt=>), its timestamp (no more than 14 days
before now, no more than a day after), then its signature: the signing input for C<i=K> is the canonicalized
Message-Instance headers up to the C<m=> it names, the DKIM2-Signature
headers below it, and itself with an empty C<s=> value, in that order
(-11 section 12.8). Every item in C<s=> whose algorithm is known and
whose key can be fetched is checked and must verify; an item whose key is absent is
skipped if another item verifies.

=item 5.

B<Chain of custody> (-11 section 7.1). After an C<nd=> hop, the next
C<d=> must be the C<nd=> domain. Otherwise an C<nd=> hop, or one with a
null C<mf=>, must have its C<d=> the same as or above a C<rt=> domain of
the hop before; any other hop its C<mf=> domain the same as or below one.
Every non-null C<mf=> must be the same as or below its own C<d=>. Domains
are compared as A-labels; a domain literal never matches.

=item 6.

B<From> (-11 section 11). The From at C<m=1> must be Authentic for
C<i=1>, and a From changed at C<m=k> for the lowest C<i=> whose C<m=> is
C<k> or more: one From field, one mailbox, its domain the same as or below
C<d=>.

=back

=head1 AUTHOR

Bron Gondwana E<lt>brong@fastmailteam.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2025-2026 Fastmail Pty Ltd.  This is free software; you can
redistribute it and/or modify it under the same terms as Perl itself.

=cut
