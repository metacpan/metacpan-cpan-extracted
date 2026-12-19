use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use MIME::Base64 qw(encode_base64);
use Email::MIME;
use DKIM2TestKeys;
use Mail::DKIM2;
use Mail::DKIM2::Common qw(build_signing_input);

# -11 sections 11.2 and 14.8: a Message-Instance above m=1 whose Body Recipe
# is not null must change From in the same instance, to one that is
# Authentic for the hop that added it. A From that is already Authentic for
# that hop need not change.

my $EOL = "\015\012";
my $CB  = DKIM2TestKeys::pubkey_callback();

# i=1 by test1, From a@test1.dkim2.com, to the list at test2.
sub original {
    my ($rt) = @_;
    $rt //= 'list@test2.dkim2.com';
    my $plain = join($EOL, 'From: Author <a@test1.dkim2.com>', "To: $rt",
        'Subject: a post', '', 'hello list', '');
    my $mi = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($plain));
    return forge_sign("Message-Instance: " . $mi->as_string . $EOL . $plain,
        'test1.dkim2.com', 'a@test1.dkim2.com', $rt);
}

# $message with a DKIM2-Signature by $domain over it, made without the
# Signer's own checks.
sub forge_sign {
    my ($message, $domain, $mf, $rt) = @_;
    my $chain = Mail::DKIM2::Chain->from_message($message);
    my $sig = Mail::DKIM2::Signature->new(
        Sequence => ($chain->top_signature_number // 0) + 1,
        Version => $chain->top_instance, Timestamp => time,
        Domain => $domain, MailFrom => $mf, RcptTo => [$rt],
        Signatures => [['sel1', 'rsa-sha256', '']]);
    my $input = build_signing_input(
        instances  => [ map { $chain->instance_field($_) } $chain->instance_numbers ],
        signatures => [ map { $chain->signature_field($_) } $chain->signature_numbers ],
        signing    => $sig->as_folded_string);
    my $key = DKIM2TestKeys::private_key($domain, 'sel1');
    $sig->set_tag('s', 'sel1:rsa-sha256:' . encode_base64($key->sign_message($input, 'SHA256', 'v1.5'), ''));
    return $sig->as_folded_string . $EOL . $message;
}

# $previous as a hop changed it ($edit works on the text), with the
# Message-Instance that records the change; null => 1 makes its Body Recipe
# null.
sub changed {
    my ($previous, $edit, %o) = @_;
    my $now = $edit->($previous);
    my $mi = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($now), Email::MIME->new($previous));
    $mi->set_null_body_recipe if $o{null};
    return "Message-Instance: " . $mi->as_string . $EOL . $now;
}

my $footer  = sub { $_[0] . "-- $EOL" . "list footer$EOL" };
my $subject = sub { $_[0] =~ s/^Subject: /Subject: [list] /mr };
my $from    = sub { $_[0] =~ s/^From: [^\r]*/From: Author via list <list\@test2.dkim2.com>/mr };

sub verify {
    my ($message) = @_;
    my $v = Mail::DKIM2::Verifier->new(SkipTimestampCheck => 1, PubkeyCallback => $CB,
        AcceptLocalPass => ['test2.dkim2.com']);
    return $v->load($message)->result_detail;
}

sub signer_says {
    my ($message, $domain) = @_;
    my $s = Mail::DKIM2::Signer->new(Domain => $domain, Selector => 'sel1',
        Key => DKIM2TestKeys::private_key($domain, 'sel1'),
        MailFrom => "<list\@$domain>", RcptTo => ['<u@test3.dkim2.com>'])->load($message);
    return $s->result eq 'signed' ? 'signed' : $s->details;
}

my @list = ('test2.dkim2.com', 'list@test2.dkim2.com', 'u@test3.dkim2.com');
my $UNCHANGED = 'permerror (PERMERROR: Message-Instance m=2 From header field is unchanged)';

{
    my $m = changed(original(), $footer);
    is(verify(forge_sign($m, @list)), $UNCHANGED, 'body changed, From kept: PERMERROR naming m=2');
    is(signer_says($m, 'test2.dkim2.com'), 'Message-Instance m=2 From header field is unchanged',
        '... and the Signer refuses');
}
{
    my $m = changed(original(), sub { $from->($footer->($_[0])) });
    like(verify(forge_sign($m, @list)), qr/^pass /, 'body and From changed together: pass');
    is(signer_says($m, 'test2.dkim2.com'), 'signed', '... and the Signer signs');
}
{
    my $m = changed(original(), sub { $footer->($_[0]) =~ s/^From: [^\r]*/From: x\@test4.dkim2.com/mr });
    is(verify(forge_sign($m, @list)),
        'fail (FAIL: DKIM2-Signature i=2 matching From is not authentic)',
        'From changed to one the hop cannot make Authentic: the section 11 FAIL');
}
{
    my $m = changed(original('fwd@test1.dkim2.com'), $footer);
    like(verify(forge_sign($m, 'test1.dkim2.com', 'fwd@test1.dkim2.com', 'u@test3.dkim2.com')), qr/^pass /,
        'body changed by a hop the From is already Authentic for: pass');
    is(signer_says($m, 'test1.dkim2.com'), 'signed', '... and its Signer signs');
}
{
    my $m = changed(original(), $footer, null => 1);
    is(verify(forge_sign($m, @list)), 'localpass (Message-Instance m=2 has a null recipe)',
        'a Null Recipe from an accepted domain, From kept: localpass');
    is(signer_says($m, 'test2.dkim2.com'), 'signed', '... and the Signer signs');
}
{
    my $m = changed(original(), $subject);
    like(verify(forge_sign($m, @list)), qr/^pass /, 'a header-only change, From kept: pass');
    is(signer_says($m, 'test2.dkim2.com'), 'signed', '... and the Signer signs');
}
{
    # The From change has to be in the instance that changed the body.
    my $m = changed(changed(original(), $footer), $from);
    like($m, qr/\AMessage-Instance: m=3;/, 'fixture: body in m=2, From in m=3');
    is(verify(forge_sign($m, @list)), $UNCHANGED, 'From changed one instance later: PERMERROR naming m=2');
    is(signer_says($m, 'test2.dkim2.com'), 'Message-Instance m=2 From header field is unchanged',
        '... and the Signer refuses');
}

done_testing;
