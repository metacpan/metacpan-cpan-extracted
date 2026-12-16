use strict;
use warnings;
use Test::Lib;
use Test::Net::SAML2;
use File::Temp qw(tempdir);
use POSIX qw(strftime);
use XML::LibXML;

use Net::SAML2::Object::Response;
use Net::SAML2::Protocol::Assertion;
use Net::SAML2::XML::Util qw(no_saml_in_signature);
use XML::Enc;
use XML::Sig;

# XSW via the content of a <ds:Signature>.
#
# The enveloped-signature transform removes the whole <ds:Signature>
# before the signed element is digested, so nothing in it, such as the
# content of a <ds:Object> or of the <ds:KeyInfo>, is covered by that
# signature.  The Signature of a Response sits right after its
# <saml:Issuer>, ahead of the genuine Assertion in document order, so
# an Assertion hidden there was found first and used.  A document with
# a SAML element inside a Signature is refused.

my $dir = tempdir(CLEANUP => 1);
my $idp_key = "$dir/idp.key";
my $idp_crt = "$dir/idp.crt";
system("openssl genrsa -out $idp_key 2048 2>/dev/null") == 0 or die "idp keygen";
system("openssl req -new -x509 -key $idp_key -out $idp_crt -days 1 "
     . "-subj '/CN=Test IdP' 2>/dev/null") == 0 or die "idp certgen";

my $NS_DSIG = 'http://www.w3.org/2000/09/xmldsig#';

sub make_assertion {
    my %p = @_;
    my $id     = $p{id};
    my $nameid = $p{nameid};
    my $now    = strftime("%Y-%m-%dT%H:%M:%SZ", gmtime(time - 60));
    my $exp    = strftime("%Y-%m-%dT%H:%M:%SZ", gmtime(time + 3600));

    return <<"XML";
<saml:Assertion xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion"
                ID="$id" Version="2.0" IssueInstant="$now">
  <saml:Issuer>http://idp.test/idp</saml:Issuer>
  <saml:Subject>
    <saml:NameID Format="urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress">$nameid</saml:NameID>
    <saml:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer">
      <saml:SubjectConfirmationData NotOnOrAfter="$exp" Recipient="http://sp.test/saml/post"/>
    </saml:SubjectConfirmation>
  </saml:Subject>
  <saml:Conditions NotBefore="$now" NotOnOrAfter="$exp">
    <saml:AudienceRestriction>
      <saml:Audience>http://sp.test</saml:Audience>
    </saml:AudienceRestriction>
  </saml:Conditions>
  <saml:AuthnStatement AuthnInstant="$now" SessionIndex="_sess_$id">
    <saml:AuthnContext>
      <saml:AuthnContextClassRef>urn:oasis:names:tc:SAML:2.0:ac:classes:Password</saml:AuthnContextClassRef>
    </saml:AuthnContext>
  </saml:AuthnStatement>
</saml:Assertion>
XML
}

sub make_response {
    my ($inner) = @_;
    my $now = strftime("%Y-%m-%dT%H:%M:%SZ", gmtime());
    return <<"XML";
<samlp:Response xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol"
                xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion"
                ID="_resp_1" InResponseTo="_req_1"
                Version="2.0" IssueInstant="$now"
                Destination="http://sp.test/saml/post">
  <saml:Issuer>http://idp.test/idp</saml:Issuer>
  <samlp:Status>
    <samlp:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success"/>
  </samlp:Status>
$inner
</samlp:Response>
XML
}

my %signer_args = (
    x509               => 1,
    key                => $idp_key,
    cert               => $idp_crt,
    no_xml_declaration => 1,
);

# Sign the Assertion only, with its Signature right after its Issuer
sub sign_assertion {
    my ($xml) = @_;
    my $signed = XML::Sig->new({ %signer_args })->sign($xml);
    my ($sig) = $signed =~ m{(<dsig:Signature\b.*</dsig:Signature>)}s;
    $signed =~ s{\Q$sig\E}{}s;
    $signed =~ s{(</saml:Issuer>)}{$1$sig}s;
    return $signed;
}

# Sign the root element only (not elements within it)
sub sign_response {
    my ($xml, $root) = @_;
    $root //= 'Response';
    return XML::Sig->new({
        %signer_args,
        ns      => { samlp => 'urn:oasis:names:tc:SAML:2.0:protocol' },
        id_attr => "/samlp:${root}[\@ID]",
    })->sign($xml);
}

my $P_RESPONSE  = '/*/ds:Signature';
my $P_ASSERTION = '//saml:Assertion/ds:Signature';

sub _signature {
    my ($signed, $path) = @_;
    my $dom = XML::LibXML->load_xml(string => $signed);
    my $xp = XML::LibXML::XPathContext->new($dom);
    $xp->registerNs(ds   => $NS_DSIG);
    $xp->registerNs(saml => 'urn:oasis:names:tc:SAML:2.0:assertion');
    my ($sig) = $xp->findnodes($path) or die "no Signature at $path";

    # The Signature of the root element belongs right after its
    # <saml:Issuer>; XML::Sig appends it.  The digest is unaffected:
    # the Signature is removed before digesting.
    if ($path eq $P_RESPONSE) {
        my ($status) = $xp->findnodes('/*/*[local-name()="Status"]');
        $sig->parentNode->insertBefore($sig, $status);
    }
    return ($dom, $xp, $sig);
}

# The document with the Signature of its root element in its schema
# position
sub move_signature {
    my ($dom) = _signature($_[0], $P_RESPONSE);
    return $dom->toString;
}

# Hide $hidden (XML) in the Signature at $path: in a new <ds:Object>, or
# in its <ds:KeyInfo>
sub hide {
    my ($signed, $hidden, %opt) = @_;
    my ($dom, $xp, $sig) = _signature($signed, $opt{path} // $P_RESPONSE);

    my $node = XML::LibXML->load_xml(string => $hidden)
        ->documentElement->cloneNode(1);
    if (($opt{in} // 'Object') eq 'Object') {
        my $obj = $dom->createElementNS($NS_DSIG, 'ds:Object');
        $obj->appendChild($node);
        $sig->appendChild($obj);
    }
    else {
        my ($keyinfo) = $xp->findnodes('ds:KeyInfo', $sig) or die "no KeyInfo";
        $keyinfo->appendChild($node);
    }
    return $dom->toString;
}

sub parse {
    my ($xml, @args) = @_;
    return Net::SAML2::Protocol::Assertion->new_from_xml(
        xml => $xml,
        @args ? @args : (cacert => $idp_crt),
    );
}

my $GUARD = qr/XSW guard: SAML element <saml:\w+> found inside a <ds:Signature>/;

my $forged = make_assertion(id => '_forged_1', nameid => 'admin@victim.com');
my $legit  = make_assertion(id => '_legit_1',  nameid => 'lowuser@victim.com');

# ============================================================
# Net::SAML2::Protocol::Assertion
# ============================================================

# The Response is signed
{
    my $signed = sign_response(make_response($legit));
    my $a = eval { parse(move_signature($signed)) };
    is($a && $a->nameid, 'lowuser@victim.com',
        'sanity: Response-only signature parses') or diag $@;

    for my $in (qw(Object KeyInfo)) {
        throws_ok(sub { parse(hide($signed, $forged, in => $in)) }, $GUARD,
            "signed Response: Assertion in its Signature ($in) is refused");
    }

    # Not only a whole Assertion
    throws_ok(
        sub {
            parse(hide($signed,
                '<saml:Subject xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion">'
              . '<saml:NameID>admin@victim.com</saml:NameID></saml:Subject>'));
        },
        $GUARD,
        'signed Response: any SAML element in its Signature is refused');

    # The namespace counts, not the prefix
    (my $unprefixed = $forged) =~ s/saml://g;
    $unprefixed =~ s/xmlns:saml=/xmlns=/;
    throws_ok(
        sub { parse(hide($signed, $unprefixed)) },
        qr/XSW guard: SAML element <Assertion> found inside a <ds:Signature>/,
        'signed Response: Assertion without a prefix in its Signature is refused');

    # No trust anchor: the guard does not depend on verification
    throws_ok(
        sub {
            parse(hide($signed, $forged), insecure_trust_embedded_cert => 1);
        },
        $GUARD,
        'insecure_trust_embedded_cert: Assertion in a Signature is refused');
}

# The Response and its Assertion are signed
{
    my $signed = sign_response(make_response(sign_assertion($legit)));
    # The Response Signature must precede the Assertion, as the schema
    # requires: XML::Sig moves each Signature to the end of its parent
    # after checking it, which breaks a Response digest checked later.
    my $a = eval { parse(move_signature($signed)) };
    is($a && $a->nameid, 'lowuser@victim.com',
        'sanity: Response and Assertion signatures parse') or diag $@;

    for my $path ($P_RESPONSE, $P_ASSERTION) {
        throws_ok(sub { parse(hide($signed, $forged, path => $path)) }, $GUARD,
            "signed Response and Assertion: Assertion in the Signature at $path is refused");
    }
}

# Only the Assertion is signed
{
    my $signed = make_response(sign_assertion($legit));
    my $a = eval { parse($signed) };
    is($a && $a->nameid, 'lowuser@victim.com',
        'sanity: Assertion-only signature parses') or diag $@;

    for my $in (qw(Object KeyInfo)) {
        throws_ok(
            sub { parse(hide($signed, $forged, path => $P_ASSERTION, in => $in)) },
            $GUARD,
            "signed Assertion: Assertion in its Signature ($in) is refused");
    }
}

# A signed Response with no Assertion of its own: the forged one is the
# only Assertion in the document.
{
    my $signed = sign_response(make_response(''));
    throws_ok(sub { parse(hide($signed, $forged)) }, $GUARD,
        'no Assertion in the signed Response: Assertion in its Signature is refused');
}

# Artifact binding: a signed ArtifactResponse wrapping the Response
{
    my $now = strftime("%Y-%m-%dT%H:%M:%SZ", gmtime());
    my $inner = make_response($legit);
    my $signed = sign_response(<<"XML", 'ArtifactResponse');
<samlp:ArtifactResponse xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol"
                        xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion"
                        ID="_art_resp_1" InResponseTo="_req_2" Version="2.0"
                        IssueInstant="$now">
  <saml:Issuer>http://idp.test/idp</saml:Issuer>
  <samlp:Status>
    <samlp:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success"/>
  </samlp:Status>
$inner
</samlp:ArtifactResponse>
XML
    my $a = eval { parse(move_signature($signed)) };
    is($a && $a->nameid, 'lowuser@victim.com',
        'sanity: signed ArtifactResponse parses') or diag $@;

    throws_ok(sub { parse(hide($signed, $forged)) }, $GUARD,
        'signed ArtifactResponse: Assertion in its Signature is refused');
}

# An encrypted Assertion: the Signature is only visible once decrypted
{
    my $sp_key = "$dir/sp.key";
    my $sp_crt = "$dir/sp.crt";
    system("openssl genrsa -out $sp_key 2048 2>/dev/null") == 0 or die "sp keygen";
    system("openssl req -new -x509 -key $sp_key -out $sp_crt -days 1 "
         . "-subj '/CN=Test SP' 2>/dev/null") == 0 or die "sp certgen";

    my $encrypt = sub {
        my ($xml) = @_;
        # Only the Assertion, without the Response made to modify it in
        my ($assertion) = XML::LibXML->load_xml(string => $xml)
            ->findnodes('//*[local-name()="Assertion"][not(ancestor::*[local-name()="Signature"])]');
        my $encrypted = XML::Enc->new({
            cert               => $sp_crt,
            no_xml_declaration => 1,
        })->encrypt($assertion->toString);
        return make_response(
            "<saml:EncryptedAssertion>$encrypted</saml:EncryptedAssertion>");
    };

    my $signed = make_response(sign_assertion($legit));
    my $a = eval { parse($encrypt->($signed), cacert => $idp_crt, key_file => $sp_key) };
    is($a && $a->nameid, 'lowuser@victim.com',
        'sanity: encrypted signed Assertion parses') or diag $@;

    throws_ok(
        sub {
            parse($encrypt->(hide($signed, $forged, path => $P_ASSERTION)),
                cacert => $idp_crt, key_file => $sp_key);
        },
        $GUARD,
        'encrypted Assertion: Assertion in its Signature is refused once decrypted');

    # An <xenc:EncryptedData> that is not in an EncryptedAssertion is
    # decrypted as well: a forged Assertion encrypted for the SP (anyone
    # can, with its certificate) and hidden in the Signature of a signed
    # Response only shows up once decrypted.
    {
        my $encrypted = XML::Enc->new({
            cert               => $sp_crt,
            no_xml_declaration => 1,
        })->encrypt($forged);
        my $signed = sign_response(make_response($legit));
        my $hidden = hide($signed, qq{<x:w xmlns:x="urn:wrapper">$encrypted</x:w>});

        throws_ok(
            sub { parse($hidden, cacert => $idp_crt, key_file => $sp_key) },
            $GUARD,
            'signed Response: encrypted Assertion in its Signature is refused once decrypted');

        # Without the key it is never decrypted, and never read
        my $a = eval { parse($hidden) };
        is($a && $a->nameid, 'lowuser@victim.com',
            'signed Response: encrypted data in its Signature is not read without the key')
            or diag $@;
    }
}

# Several assertions in a signed Response are all covered by its
# signature; the first is used.
{
    my $signed = sign_response(make_response(
        make_assertion(id => '_legit_3', nameid => 'first@victim.com')
      . make_assertion(id => '_legit_4', nameid => 'second@victim.com')));
    my $a = eval { parse($signed) };
    is($a && $a->nameid, 'first@victim.com',
        'multiple Assertions in a signed Response: the first is used')
        or diag $@;
}

# A signed Assertion in the <saml:Advice> of the Response's own,
# unsigned, Assertion (as eHerkenning sends) is supporting evidence.
# Being signed itself must not make it the one used.
{
    my $advice = sign_assertion(
        make_assertion(id => '_advice_1', nameid => 'advice@victim.com'));
    my $outer = make_assertion(id => '_outer_1', nameid => 'outer@victim.com');
    $outer =~ s{(<saml:AuthnStatement\b)}{<saml:Advice>$advice</saml:Advice>$1}
        or die "no place for the Advice";

    my $a = eval { parse(move_signature(sign_response(make_response($outer)))) };
    is($a && $a->nameid, 'outer@victim.com',
        'signed Advice Assertion: the Response\'s own Assertion is used')
        or diag $@;
}

# ============================================================
# Net::SAML2::Object::Response
# ============================================================
{
    my $signed = sign_response(make_response($legit));

    for my $case (
        [ 'cacert, signature required',
          cacert => $idp_crt, require_signed_response => 1 ],
        [ 'cacert, signature not required',
          cacert => $idp_crt, require_signed_response => 0 ],
        [ 'no trust anchor',
          insecure_trust_embedded_cert => 1, require_signed_response => 0 ],
    ) {
        my ($name, @args) = @$case;
        my $args = \@args;
        my $r = eval {
            Net::SAML2::Object::Response->new_from_xml(
                xml => move_signature($signed), @$args);
        };
        ok($r, "sanity: Object::Response accepts the signed Response ($name)")
            or diag $@;

        for my $in (qw(Object KeyInfo)) {
            throws_ok(
                sub {
                    Net::SAML2::Object::Response->new_from_xml(
                        xml => hide($signed, $forged, in => $in), @$args);
                },
                $GUARD,
                "Object::Response: Assertion in the Signature ($in) is refused ($name)");
        }
    }

    throws_ok(
        sub {
            Net::SAML2::Object::Response->new_from_xml(
                xml    => hide(make_response(sign_assertion($legit)), $forged,
                              path => $P_ASSERTION),
                cacert => $idp_crt,
                require_signed_response => 0,
            );
        },
        $GUARD,
        'Object::Response: Assertion in the Signature of an Assertion is refused');
}

# ============================================================
# Net::SAML2::XML::Util::no_saml_in_signature
# ============================================================
{
    my $signed = sign_response(make_response(sign_assertion($legit)));
    my $dom = XML::LibXML->load_xml(string => $signed);
    is(no_saml_in_signature($dom), $dom,
        'no_saml_in_signature returns a document with clean Signatures');

    # Not a SAML element: of no use to an attacker, and not ours to judge
    lives_ok(
        sub {
            no_saml_in_signature(XML::LibXML->load_xml(
                string => hide($signed, '<other xmlns="urn:example:other"/>')));
        },
        'no_saml_in_signature accepts a non-SAML element in a Signature');

    throws_ok(
        sub {
            no_saml_in_signature(XML::LibXML->load_xml(string => hide($signed,
                '<samlp:Status xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol"/>')));
        },
        qr/XSW guard: SAML element <samlp:Status> found inside a <ds:Signature>/,
        'no_saml_in_signature refuses a SAML protocol element in a Signature');
}

done_testing;
