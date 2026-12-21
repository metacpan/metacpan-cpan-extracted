#!/usr/bin/perl
# -12 sections 13 and 14.1: a message that verifies but has a Null Recipe is
# Correctly Transported and not Fully Verified: localpass, the details naming
# the lowest instance that holds one. fully_verified() is true exactly for a
# pass, and never in HeadersOnly mode.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use lib "$FindBin::Bin/../lib";
use Email::MIME;
use Mail::DKIM2::MessageInstance;
use Mail::DKIM2::Signer;
use Mail::DKIM2::Verifier;
use DKIM2TestKeys;

my $EOL = "\015\012";
my $PLAIN = join($EOL,
    'Message-Id: <post@test1.dkim2.com>',
    'From: Author <author@test1.dkim2.com>',
    'To: list@test2.dkim2.com',
    'Subject: a post',
    '',
    'hello list',
    '');

sub sign_as {
    my ($msg, $dom, $mf, $rt) = @_;
    my $s = Mail::DKIM2::Signer->new(
        Domain => $dom, Selector => 'sel1',
        Key => DKIM2TestKeys::private_key($dom, 'sel1'),
        MailFrom => $mf, RcptTo => [$rt], Timestamp => time());
    $s->PRINT($msg); $s->CLOSE;
    return $s->as_string . $EOL . $msg;
}

# i=1 by test1; then the list at test2 rewrites the body and signs i=2 over
# an m=2 whose body Recipe is null ($null) or real.
sub list_post {
    my ($null) = @_;
    my $mi = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($PLAIN));
    my $signed = sign_as("Message-Instance: " . $mi->as_string . $EOL . $PLAIN,
        'test1.dkim2.com', 'author@test1.dkim2.com', 'list@test2.dkim2.com');
    (my $mod = $signed) .= "--$EOL" . "footer$EOL";
    # -12 section 11.2: with a real body Recipe the list changes From too.
    $mod =~ s/^From: [^\015]*/From: Author via list <list\@test2.dkim2.com>/m unless $null;
    my $mi2 = Mail::DKIM2::MessageInstance->calculate(
        Email::MIME->new($mod), Email::MIME->new($signed));
    $mi2->set_null_body_recipe if $null;
    return sign_as("Message-Instance: " . $mi2->as_string . $EOL . $mod,
        'test2.dkim2.com', 'list@test2.dkim2.com', 'user@test3.dkim2.com');
}

sub verify {
    my ($text, %o) = @_;
    my $v = Mail::DKIM2::Verifier->new(SkipTimestampCheck => 1, %o);
    $v->set_pubkey_callback(DKIM2TestKeys::pubkey_callback());
    $v->load($text);
    return $v;
}

{
    my $v = verify(list_post(0));
    is($v->result, 'pass', 'a real body Recipe: pass') or diag $v->details;
    ok($v->fully_verified, '... and fully verified');
}
{
    my $v = verify(list_post(1), AcceptLocalPass => ['test2.dkim2.com']);
    is($v->result_detail, 'localpass (Message-Instance m=2 has a null recipe)',
       'a null body Recipe from an accepted domain: localpass, naming m=2');
    ok(!$v->fully_verified, '... and not fully verified');
    is($v->null_recipe_instance, 2, 'null_recipe_instance is 2');
    is($v->null_recipe_refused, undef, '... and no null_recipe_refused');
    ok($v->provisionally_verified, '... and provisionally verified');
    for my $list (undef, [], ['test1.dkim2.com'], ['dkim2.com'], ['lists.test2.dkim2.com']) {
        my $no = verify(list_post(1), AcceptLocalPass => $list);
        my $name = 'AcceptLocalPass [' . join(' ', @{ $list || [] }) . ']';
        is($no->result_detail, 'permerror (PERMERROR: Message-Instance m=2 has a null recipe)',
           "$name: permerror");
        is_deeply($no->null_recipe_refused, { m => 2, domain => 'test2.dkim2.com' },
           '... null_recipe_refused names the domain to list');
        ok(!$no->fully_verified, '... not fully verified');
    }
    is(verify(list_post(1), AcceptLocalPass => ['TEST2.dkim2.com.'])->result, 'localpass',
       'a listed domain matches whatever its case, with a trailing dot');
    is(verify(list_post(1), AcceptAnyLocalPass => 1)->result, 'localpass',
       'AcceptAnyLocalPass: localpass');
    ok(!eval { verify(list_post(1), AcceptLocalPass => 'test2.dkim2.com'); 1 },
       'AcceptLocalPass must be an arrayref');
    is(verify(list_post(0))->null_recipe_instance, undef, 'a real Recipe: no null_recipe_instance');
}
{
    # localpass says everything else verified: a broken i=2 signature over
    # the null is a fail.
    (my $bad = list_post(1)) =~ s/(DKIM2-Signature: i=2;.*?s=sel1:rsa-sha256:\s*)([A-Za-z0-9+\/])/$1 . ($2 eq 'A' ? 'B' : 'A')/se
        or die 'fixture';
    is(verify($bad)->result_detail, 'fail (FAIL: DKIM2-Signature i=2 selector sel1 incorrect signature)',
       'a bad signature over a null is a fail');
    (my $dup = list_post(1)) =~ s/^(Message-Instance: m=1;.*?\015\012)(?![ \t])/$1$1/ms or die 'fixture';
    is(verify($dup)->result_detail, 'permerror (PERMERROR: Message-Instance m=1 is duplicated)',
       'a duplicated instance is a permerror');
}
{
    # Two nulls: the lowest m= is named.
    my $two = list_post(1);
    my $mod = $two . "more$EOL";
    my $mi3 = Mail::DKIM2::MessageInstance->calculate(Email::MIME->new($mod), Email::MIME->new($two));
    $mi3->set_null_body_recipe;
    my $three = sign_as("Message-Instance: " . $mi3->as_string . $EOL . $mod,
        'test3.dkim2.com', 'user@test3.dkim2.com', 'user@test4.dkim2.com');
    is(verify($three, AcceptLocalPass => ['test2.dkim2.com', 'test3.dkim2.com'])->result_detail,
       'localpass (Message-Instance m=2 has a null recipe)',
       'two nulls, both accepted: the lowest is named');
    is(verify($three, AcceptLocalPass => ['test2.dkim2.com'])->result_detail,
       'permerror (PERMERROR: Message-Instance m=3 has a null recipe)',
       'two nulls, the upper one not accepted: it is named');
    is(verify($three)->result_detail,
       'permerror (PERMERROR: Message-Instance m=2 has a null recipe)',
       'two nulls, neither accepted: the lowest is named');
}
{
    my $v = verify(list_post(0), HeadersOnly => 1);
    is($v->result, 'pass', 'HeadersOnly: pass') or diag $v->details;
    ok(!$v->fully_verified, '... no body hash was checked: not fully verified');
}
{
    (my $bad = list_post(0)) =~ s/^Subject: a post/Subject: tampered/m;
    my $v = verify($bad);
    isnt($v->result, 'pass', 'a failure');
    ok(!$v->fully_verified, '... is never fully verified');
}

done_testing;
