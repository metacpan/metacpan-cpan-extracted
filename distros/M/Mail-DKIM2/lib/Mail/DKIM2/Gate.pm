package Mail::DKIM2::Gate;
use strict;
use warnings;

our $VERSION = '0.39';

use Carp ();
use Scalar::Util qw(blessed);
use Mail::DKIM2::Util ();
use Mail::DKIM2::Address ();
use Mail::DKIM2::HeaderParser;
use Mail::DKIM2::Chain;
use Mail::DKIM2::Verifier;

=head1 NAME

Mail::DKIM2::Gate - decide whether a front end may sign a message

=head1 SYNOPSIS

    my $g = Mail::DKIM2::Gate->check($message,
        PubkeyCallback => $cb, SkipTimestampCheck => 0,
        AcceptLocalPass => ['gateway.example.net']);
    unless ($g->{ok}) { warn "not signing: $g->{message}" }

=head1 DESCRIPTION

The gate shared by C<bin/dkim2sign>, C<bin/dkim2-milter> and the
authentication_milter handler
L<Mail::Milter::Authentication::Handler::DKIM2Sign>. Mail::DKIM2::Signer
checks only what it needs to sign -- it refuses a chain it cannot number (a
DKIM2-Signature with no usable C<i=>, an C<i=> or C<m=> above
C<MAX_CHAIN_LENGTH>, a duplicate) but does not verify the upstream
signatures or the Message-Instance chain. A front end that extends a DKIM2
chain should first make sure the chain is worth extending, which is what this
module decides.

=head2 check

C<< Mail::DKIM2::Gate->check($message, %opts) >> takes the whole message as a
string (CRLF line endings) or a filehandle (or an object with C<getline>),
and returns a hashref. A filehandle is read a piece at a time, its body
going straight into the Verifier, so the message is never held whole.
Options:
C<PubkeyCallback>, C<Resolver> and C<SkipTimestampCheck> are passed to the
Verifier, C<IgnorePrefixes> to both the Verifier and the Message-Instance
chain check (the caller's own header fields, hashed by neither end),
C<PolicyCallback> is passed to the Verifier too,
C<AcceptLocalPass> (new in 0.38) is passed to the Verifier too: an arrayref
of the domains whose Null Recipes this hop accepts (see L</Null body Recipes>),
C<AllowNullBodyRecipe> is deprecated, does nothing and will be removed (see
L</Null body Recipes>),
C<SigningDomain> is the C<d=> the caller will sign with: when the top
upstream signature carries C<nd=> the gate passes only if it equals that
domain (case-insensitive) and refuses otherwise ("top signature nd=X names
another domain"); without it a top C<nd=> is refused as before.
C<VerifyResult> supplies an already-computed verifier result so the upstream
signatures are not verified again; the Message-Instance chain still is.

The upstream DKIM2-Signatures are verified with a Verifier that allows an
unsigned Message-Instance above the top signature (the one the caller is about
to sign), and the Message-Instance chain must match the content and undo
cleanly down to m=1, including the header history below a null body Recipe.
Every From the signed instances have had must be Authentic (-12 section
11); a From changed in an instance no upstream signature covers is not
checked here but by L<Mail::DKIM2::Signer>, against the C<d=> it signs with.

The result has C<ok> (true to sign), C<verify_result> (C<none> without a
DKIM2-Signature), C<has_chain>, C<top_null> (the top Message-Instance has a
null body Recipe), C<covered_m> (the highest C<m=> of any DKIM2-Signature
with a valid, positive-integer C<i=>, or 0: those instances, 1 to
C<covered_m>, are signed upstream; a signature without a valid C<i=> never
counts, and the Verifier reports it as a C<permerror>), C<top_signed> (the
top Message-Instance is among them), C<unsigned_null> (the C<m=> of the
highest Message-Instance above C<covered_m> with a null body Recipe -- the
top or one under it -- or 0) and, when refusing, C<reason>
(C<upstream-chain> or C<broken-mi-chain>; C<null-body-recipe> is no longer
given since 0.29) and a human-readable C<message>. C<top_signed>, C<covered_m> and C<unsigned_null>
are new in 0.16; C<top_null> is as in 0.15.

=head2 Null body Recipes

A null body Recipe (C<"b": null>) says the previous body cannot be recreated,
and a verifier reports a message that otherwise verifies as C<localpass>
when it accepts the domain that set it, and as a PERMERROR when it does not
(-12 sections 13.1 and 14.2). A DKIM2-Signature with C<m=k> covers
Message-Instances 1 to I<k>, so every instance above the highest C<m=> of the
valid upstream signatures is unsigned, and this hop's own: typically a list
manager that rewrote the body beyond what a Recipe can record and added an
unsigned instance for the outbound signer.

Since 0.29 the gate passes such a null: downstream the message is a
C<localpass> at best, and signing records and vouches for the header
changes this hop made. C<AllowNullBodyRecipe>, which used to be
needed for that, is deprecated and does nothing.

Section 12 lets a Signer extend only a Fully Verified message, or one
covered by an arrangement. C<AcceptLocalPass> is that arrangement: the
C<d=> of the signature that first covered each null instance
(L<Mail::DKIM2::Chain/null_recipe_signers()>), matched exactly. With every
such domain listed the upstream chain is C<localpass> and the gate passes
it. Otherwise it is C<"PERMERROR: Message-Instance m=E<lt>xE<gt> has a null
recipe"> and the gate refuses it as C<upstream-chain>, naming the domain
that is not listed ("..., set by list.example.org"). A C<VerifyResult> of
C<localpass> was accepted by the verifier that gave it and is passed. A
C<VerifyResult> of C<pass> over such a chain is replaced by this gate's own
verdict. The header history below a null must still check out.

=cut

# True for a filehandle, as HeaderParser::load tells one from a string.
sub _is_handle {
    my ($input) = @_;
    return 1 if ref $input eq 'GLOB' || ref \$input eq 'GLOB';
    return 0 unless blessed $input;
    my $can = eval { $input->can('getline') };
    die $@ if ref $@;
    return $can ? 1 : 0;
}

# AllowNullBodyRecipe is retired (0.29, -09 contract E2): this hop's own
# null is always signed. Still accepted, so an existing caller does not
# croak; a true value is warned about once per process.
my $warned_allow_null;
sub _deprecated_allow_null {
    return if $warned_allow_null++;
    Carp::carp('Mail::DKIM2::Gate: AllowNullBodyRecipe is deprecated and does nothing; '
        . 'an unsigned null body Recipe is always signed (0.29)');
}

sub check {
    my ($class, $message, %o) = @_;
    Mail::DKIM2::Util::check_options("$class->check", \%o,
        qw(SigningDomain AllowNullBodyRecipe AcceptLocalPass SkipTimestampCheck
           IgnorePrefixes PubkeyCallback PolicyCallback Resolver VerifyResult));
    # Only a true value asks for the retired behaviour: hm's handler passes
    # AllowNullBodyRecipe => 0 on every call.
    _deprecated_allow_null() if $o{AllowNullBodyRecipe};

    # A filehandle is read a piece at a time: the header fields here, the body
    # straight into the Verifier below, so the message is never held whole.
    my $fh = _is_handle($message) ? $message : undef;
    if ($fh) {
        my $head = '';
        Mail::DKIM2::HeaderParser::_read_handle($fh, sub { $head .= $_[0]; 1 }, 1);
        $message = $head;
    }
    # The chain as its fields number it (Mail::DKIM2::Chain): which
    # signatures and instances there are, and how far the signatures reach.
    my $chain   = Mail::DKIM2::Chain->from_message($message);
    my $has_dk2 = $chain->count('DKIM2-Signature') ? 1 : 0;
    my $top_sig = $chain->top_signature;
    my $top_nd  = $top_sig && length($top_sig->next_domain // '') ? 1 : 0;

    # nd= bridge: a top signature with nd= may be extended only by the domain
    # it names. A caller-supplied VerifyResult came from a plain verifier that
    # refuses any top nd=, so recompute it when we know our own d=.
    my $sd = $o{SigningDomain};
    my $verify_result = $o{VerifyResult};
    $verify_result = undef
        if defined $sd && length $sd && $has_dk2 && $top_nd;
    # One Verifier, the body streamed through it. It walks the
    # Message-Instance chain before it looks at a signature, so with no
    # signature, or with the signatures verified already (VerifyResult), it
    # is run for the walk alone; with neither signature nor instance there is
    # nothing to walk. A walk that fails under the signatures is an
    # upstream-chain refusal below; on its own it is broken-mi-chain.
    my ($chain_ok, $chain_why) = (1, undef);
    my $instances_only = defined $verify_result || !$has_dk2;
    my $refused_null;
    if ($has_dk2 || $chain->count('Message-Instance')) {
        my $v = Mail::DKIM2::Verifier->new(
            SkipTimestampCheck => $o{SkipTimestampCheck} ? 1 : 0,
            InstancesOnly      => $instances_only ? 1 : 0,
            AcceptLocalPass    => $o{AcceptLocalPass},
            # The verifier that gave a localpass accepted its Null Recipes.
            AcceptAnyLocalPass => ($verify_result // '') =~ /\Alocalpass\b/ ? 1 : 0,
            ($o{PubkeyCallback} ? (PubkeyCallback => $o{PubkeyCallback}) : ()),
            ($o{PolicyCallback} ? (PolicyCallback => $o{PolicyCallback}) : ()),
            ($o{Resolver} ? (Resolver => $o{Resolver}) : ()),
            ($o{IgnorePrefixes} ? (IgnorePrefixes => $o{IgnorePrefixes}) : ()));
        $v->allow_unsigned_mi(1);
        $v->next_domain_ok($sd) if defined $sd && length $sd;
        $v->PRINT($message);
        Mail::DKIM2::HeaderParser::_read_handle($fh,
            sub { $v->PRINT($_[0]); !$v->stopped }) if $fh;
        $v->CLOSE();
        $refused_null = $v->null_recipe_refused;
        my $null_refusal = $refused_null && $v->result eq 'permerror'
            && $v->details eq "PERMERROR: Message-Instance m=$refused_null->{m} has a null recipe";
        if (!$instances_only) {
            $verify_result = $v->result_detail();
        } elsif ($has_dk2 && $verify_result =~ /\Apass\b/
                 && ($v->result eq 'localpass' || $null_refusal)) {
            # The caller's verdict may come from a snapshot or an older
            # verifier: a Null Recipe the signatures cover is judged here.
            $verify_result = $v->result_detail;
        } elsif ($v->result !~ /\A(?:pass|localpass|none)\z/ && !($has_dk2 && $null_refusal)) {
            ($chain_ok, $chain_why) = (0, $v->details);
        }
    }
    $verify_result //= 'none';

    my $top = $chain->top_instance;
    my %null = map { $_ => 1 }
               grep { my $mi = $chain->instance($_); $mi && $mi->unrecoverable }
               $chain->instance_numbers;
    my $top_null = ($top && $null{$top}) ? 1 : 0;
    # How far up the upstream signatures reach: every instance above the
    # highest m= any of them names is unsigned -- this hop will be the first
    # to vouch for it. Only a signature the chain could number counts: one it
    # could not is a PERMERROR to the Verifier (so the upstream-chain check
    # below refuses anyway), and is never coverage here even if a
    # caller-supplied VerifyResult said "pass".
    my $covered = $chain->covered_m;
    my $top_signed = ($top && $top <= $covered) ? 1 : 0;
    # The highest unsigned instance with a null body Recipe, the top's own or
    # one under another unsigned instance: a null nobody upstream signed.
    my ($unsigned_null) = sort { $b <=> $a } grep { $_ > $covered } keys %null;
    $unsigned_null //= 0;

    my %r = (ok => 0, verify_result => $verify_result,
             has_chain => $has_dk2, top_null => $top_null,
             top_signed => $top_signed, covered_m => $covered,
             unsigned_null => $unsigned_null);
    # -12 section 12: an upstream chain is signed over when it is Fully
    # Verified (pass), or has Null Recipes the verifier accepted (localpass).
    my $upstream_ok = $verify_result =~ /\A(?:pass|localpass)\b/;
    if ($has_dk2 && !$upstream_ok) {
        my $by = ($refused_null && $verify_result =~ /has a null recipe\)?\z/)
            ? ", set by $refused_null->{domain}" : '';
        @r{qw(reason message)} = ('upstream-chain',
            "upstream DKIM2 chain result=$verify_result$by");
    } elsif (!$chain_ok) {
        @r{qw(reason message)} = ('broken-mi-chain',
            "Message-Instance chain does not undo cleanly: $chain_why");
    } else {
        $r{ok} = 1;
    }
    return \%r;
}

1;
